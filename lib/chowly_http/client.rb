# frozen_string_literal: true

#
# ChowlyHttp
# A Shared HTTP library to standardize HTTP calls for chowly.
# Based on Faraday / We-Call and Typheous
#
module ChowlyHttp
  class Client

    attr_accessor :http_clients, :base_url, :app, :timeout, :open_timeout, :quick, :debug, :common_headers,
                  :verify_ssl, :follow_redirects, :raw, :proxy, :http_version, :logger, :param_encoder

    REDACTED = '[REDACTED]'

    # Header names whose values must never be logged in plaintext. "auth" covers
    # Authorization, Proxy-Authorization, MxAuthorization, X-Auth-* and Revel's
    # API-AUTHENTICATION (key:secret); "password" covers Breadcrumb's
    # X-Breadcrumb-Password; the rest cover Cookie/Set-Cookie plus bearer/API
    # tokens and keys. Deliberately leaves non-secret headers such as
    # x-brd-error-code visible — Datadog monitor 328681408 reads it off the logs.
    SENSITIVE_HEADER_PATTERN = /auth|cookie|token|key|secret|password/i

    #
    # initialize - Make an new instance of the client
    #
    # @param [String] app The name of the app or segment, helps with logging.
    # @param [String] base_url The base url for client if you wish to set a default
    # @param [Integer] timeout Timeout in seconds.
    # @param [boolean] quick Determines if the client should return the response or the body
    # @param [Hash] common_headers Headers to send with every client reqeust
    # @param [Logger] a tagged logger
    #
    def initialize(app: nil, proxy: nil, base_url: nil, timeout: nil, open_timeout: nil, quick: nil, debug: false, common_headers: {}, http_version: nil, verify_ssl: true, raw: false, follow_redirects: true, logger: nil, param_encoder: nil)
      self.http_clients   = {}
      self.timeout        = timeout || 15
      self.open_timeout   = open_timeout || 15
      self.app            = app || 'Chowly'
      self.base_url       = base_url
      self.common_headers = { '*' => common_headers }
      self.quick          = quick
      self.verify_ssl     = verify_ssl
      self.debug          = debug
      self.follow_redirects = follow_redirects
      self.http_version = http_version
      self.proxy = proxy
      self.param_encoder = param_encoder
      self.raw = raw
      self.logger = logger || Logger.new(STDOUT)
    end

    #
    # request - Drys up the different request methods into one place to setup calls
    #
    # @param [Symbol] method The HTTP method for the request (GET, POST, PUT, etc)
    # @param [String] url A Url
    # @param [Hash] headers Request headers
    # @param [Hash] body A payload to post to the server
    #
    # @return [Faraday::Response] The faraday response for the request
    #
    def request(method:, url:, headers: {}, body: {}, proxy: nil, quick: nil, follow_redirects: nil)
      proxy ||= self.proxy
      conn, path = nil
      if url.start_with?('http')
        full_url = url
        conn    = get_connection(url: url, proxy: proxy, follow_redirects: follow_redirects)
        _, path = url_parts(url: url)
      else
        full_url = "#{self.base_url}#{url}"
        conn = get_connection(url: full_url, proxy: proxy, follow_redirects: follow_redirects)
        _, path = url_parts(url: full_url)
      end

      quick ||= self.quick
      quick = quick.nil? ? false : quick

      default_headers = {
        'Content-Type' => 'application/json'
      }
      configured_headers = default_headers.merge(headers_for_url(url: url))
      headers            = configured_headers.merge(headers).compact

      is_json = headers.fetch('Content-Type', nil).to_s.downcase.include?('json')

      external_request_id = SecureRandom.hex(4) # Jack: Used to group logs later when searching.
      logger.info(tags: ["ExtReqID=#{external_request_id}", 'STARTED'], message: "#{method.upcase} \"#{redact_url(full_url)}\"")
      logger.info(tags: ["ExtReqID=#{external_request_id}", 'HEADERS'], message: redact_headers(headers))
      logger.info(tags: ["ExtReqID=#{external_request_id}", 'PROXY'], message: sanitize_proxy(proxy))
      logger.info(tags: ["ExtReqID=#{external_request_id}", 'BODY'], message: body) if debug
      external_request_start_time = Time.now

      begin
        resp = if method == :options
                 conn.run_request(method, path, nil, headers) do |req|
                   req.body = body.to_json if body.present? && !body.is_a?(String) && is_json
                 end
               else
                 conn.send(method, path, body) do |req|
                   req.headers = headers if headers.present?
                   req.body = body.to_json if body.present? && !body.is_a?(String) && is_json
                 end
               end

        logger.info(tags: ["ExtReqID=#{external_request_id}", 'COMPLETED'], message: "#{resp.status} #{resp.reason_phrase} in #{Time.now - external_request_start_time}ms")
        logger.info(tags: ["ExtReqID=#{external_request_id}", 'RESP BODY'], message: resp.body) if debug
        logger.info(tags: ["ExtReqID=#{external_request_id}", 'RESP HEADERS'], message: redact_headers(resp.headers))
        return resp.body if quick
        resp
      rescue Faraday::ServerError => e
        resp_err          = ChowlyHttp::Errors::ResponseCodeError.new(status_error_message(e))
        resp_err.response = redact_error_response(e.response)
        ChowlyHttp::Exceptions.raise_error(resp_err)
      rescue Faraday::ConnectionFailed => e
        resp_err          = ChowlyHttp::Errors::ResponseCodeError.new(e.message)
        resp_err.response = { status: 407 }

        logger.info(tags: ["ExtReqID=#{external_request_id}", 'COMPLETED'], message: "407 Proxy Authentication Required in #{Time.now - external_request_start_time}ms")

        ChowlyHttp::Exceptions.raise_error(resp_err)
      rescue Faraday::TimeoutError => e
        logger.info(tags: ["ExtReqID=#{external_request_id}", 'COMPLETED'], message: "Request Timed out after #{Time.now - external_request_start_time}ms")
        raise ChowlyHttp::Errors::TimeoutError, 'Connection Timed Out.'
      rescue Faraday::ClientError => e
        logger.info(tags: ["ExtReqID=#{external_request_id}", 'COMPLETED'], message: "#{e.response[:status]} in #{Time.now - external_request_start_time}ms")
        logger.info(tags: ["ExtReqID=#{external_request_id}", 'RESP BODY'], message: e.response[:body]) if debug
        logger.info(tags: ["ExtReqID=#{external_request_id}", 'RESP HEADERS'], message: redact_headers(e.response[:headers]))
        logger.info(tags: ["ExtReqID=#{external_request_id}", 'ERROR MESSAGE'], message: status_error_message(e))
        resp_err = ChowlyHttp::Errors::ResponseCodeError.new(e)
        resp_err.response = redact_error_response(resp_err.response)
        ChowlyHttp::Exceptions.raise_error(resp_err)
      end
    end

    #
    # get - Send a HTTP get to an endpoint
    #
    # @param [String] url A URL
    # @param [Hash] headers HTTP Headers for the request
    #
    # @return [Faraday::Response] The response object for the request
    #
    def get(url:, headers: {}, params: {}, quick: nil, follow_redirects: nil)
      request(method: :get, url: url, body: params, headers: headers, quick: quick, follow_redirects: follow_redirects)
    end

    #
    # post - Send a HTTP Post to an endpoint
    #
    # @param [String] url A URL
    # @param [Hash] body A payload for the post, usually a hash, will be converted to json
    # @param [Hash] headers HTTP Headers for the request
    #
    # @return [Faraday::Response] The response object for the request
    #
    def post(url:, body: {}, headers: {}, quick: nil, follow_redirects: nil)
      request(method: :post, url: url, body: body, headers: headers, quick: quick, follow_redirects: follow_redirects)
    end

    #
    # put - Send a HTTP Put to an endpoint
    #
    # @param [String] url A URL
    # @param [Hash] body A payload for the put, usually a hash, will be converted to json
    # @param [Hash] headers HTTP Headers for the request
    #
    # @return [Faraday::Response] The response object for the request
    #
    def put(url:, body: {}, headers: {}, quick: nil, follow_redirects: nil)
      request(method: :put, url: url, body: body, headers: headers, quick: quick, follow_redirects: follow_redirects)
    end

    #
    # patch - Send a HTTP Patch to an endpoint
    #
    # @param [String] url A URL
    # @param [Hash] body A payload for the put, usually a hash, will be converted to json
    # @param [Hash] headers HTTP Headers for the request
    #
    # @return [Faraday::Response] The response object for the request
    #
    def patch(url:, body: {}, headers: {}, quick: nil, follow_redirects: nil)
      request(method: :patch, url: url, body: body, headers: headers, quick: quick, follow_redirects: follow_redirects)
    end

    #
    # delete - Send a HTTP Patch to an endpoint
    #
    # @param [String] url A URL
    # @param [Hash] headers HTTP Headers for the request
    #
    # @return [Faraday::Response] The response object for the request
    #
    def delete(url:, headers: {}, quick: nil, follow_redirects: nil)
      request(method: :delete, url: url, headers: headers, quick: quick, follow_redirects: follow_redirects)
    end

    private

      #
      # get_connection - Find or creates a connection for a given domain
      #
      # @param [String] url A URL
      #
      # @return [Faraday::Connection] A connection tied to the requested domain
      #
      def get_connection(url:, proxy: nil, follow_redirects: nil)
        proxy = proxy.presence || self.proxy

        host, = url_parts(url: url)
        env = ENV['RAILS_ENV'] || ENV['RACK_ENV'] || 'unknown'

        follow_redirects = !follow_redirects.nil? ? follow_redirects : self.follow_redirects

        self.http_clients[proxy.to_s] ||= {}
        self.http_clients[proxy.to_s][host] ||= {}
        self.http_clients[proxy.to_s][host][follow_redirects] ||= Chow::Call::Connection.new(host: host, app: self.app, env: env, timeout: timeout, open_timeout: open_timeout) do |conn|
          conn.ssl[:verify] = self.verify_ssl
          conn.request  :url_encoded
          conn.response :json, content_type: /\bjson(Camel)?/ unless self.raw
          conn.response :raise_error
          conn.response :follow_redirects, limit: 3, standards_compliant: true if follow_redirects
          if self.debug
            conn.response :logger, ::Logger.new(STDOUT), bodies: true do |log|
              # Faraday's own logger dumps every request/response header to STDOUT,
              # so it needs the same credential redaction as redact_headers above.
              log.filter(/^([^:\n]*(?:#{SENSITIVE_HEADER_PATTERN.source})[^:\n]*: ).*$/i, '\1"[REDACTED]"')
            end
          end
          conn.proxy = Faraday::ProxyOptions.from(proxy) if proxy.present?
          conn.options.params_encoder = self.param_encoder if self.param_encoder.present?
          conn.adapter :typhoeus, http_version: self.http_version if self.http_version.present?
        end
      end

      #
      # headers_for_url - Returns headers configured for a specific request
      #
      # @param [String] url The url to lookup the related headers for.
      # @param [String] state A key in case certain headers should be applied to certain requests only
      #
      # @return [Hash] All headers that apply to a request
      #
      def headers_for_url(url:, state: 'default')
        host           = URI.parse(url).host
        global_headers = self.common_headers.fetch('*', {})
        host_headers   = self.common_headers.fetch("#{host}-#{state}", {})
        global_headers.merge(host_headers)
      end

      #
      # url_parts - Convert a url into the host and path portion
      #
      # @param [String] url A URL
      #
      # @return [string, string] The two url parts relevant to Faraday
      #
      def url_parts(url:)
        uri    = URI.parse(url)
        port   = uri.default_port == uri.port ? '' : ":#{uri.port}"
        domain = "#{uri.scheme}://#{uri.host}#{port}/"
        path   = url.sub(domain, '')
        [domain, path]
      end

      #
      # redact_headers - Return a copy of the headers with the value of any
      # sensitive header (see SENSITIVE_HEADER_PATTERN) replaced by REDACTED,
      # so credentials never reach the log store.
      #
      # The copy keeps the input's type. Faraday hands response and request
      # headers over as Faraday::Utils::Headers, a case-insensitive Hash, and
      # callers read them that way off a raised error: Toast sends `retry-after`
      # in lowercase and its clients read e.headers['Retry-After']. A plain-Hash
      # copy turns that lookup into nil, so a 429 retries without waiting.
      #
      # @param [Hash, Faraday::Utils::Headers] headers
      #
      # @return [Hash, Faraday::Utils::Headers] a copy of the same type with
      #   sensitive values redacted
      #
      def redact_headers(headers)
        return headers unless headers.respond_to?(:each)

        redacted = headers.is_a?(Faraday::Utils::Headers) ? Faraday::Utils::Headers.new : {}
        headers.each { |name, value| redacted[name] = sensitive_name?(name) ? REDACTED : value }
        redacted
      end

      # Header and query-param names share SENSITIVE_HEADER_PATTERN: Google Places sends key=.
      def sensitive_name?(name)
        SENSITIVE_HEADER_PATTERN.match?(name.to_s)
      end

      #
      # redact_url - Return the url with the value of every sensitive query
      # param replaced by REDACTED, as the same type it came in (Faraday keeps
      # a URI on the error's request). A url with no sensitive param comes back
      # untouched, so most log lines don't change; a query that cannot be
      # parsed is dropped.
      #
      # @param [URI, String, nil] url
      #
      # @return [URI, String, nil]
      #
      def redact_url(url)
        return url if url.nil?

        uri = URI.parse(url.to_s)
        return url unless uri.query

        begin
          pairs = URI.decode_www_form(uri.query)
          return url unless pairs.any? { |name, _| sensitive_name?(name) }

          uri.query = URI.encode_www_form(pairs.map { |name, value| [name, sensitive_name?(name) ? REDACTED : value] })
        rescue ArgumentError
          uri.query = nil
        end
        url.is_a?(URI::Generic) ? uri : uri.to_s
      rescue URI::InvalidURIError
        REDACTED
      end

      #
      # redact_params - Return a copy of the query params with sensitive values
      # replaced by REDACTED.
      #
      # @param [Hash, nil] params
      #
      # @return [Hash, nil]
      #
      def redact_params(params)
        return params unless params.respond_to?(:each_with_object)

        params.each_with_object({}) { |(name, value), redacted| redacted[name] = sensitive_name?(name) ? REDACTED : value }
      end

      #
      # redact_body - Return the request body with the value of every sensitive
      # top-level key replaced by REDACTED. #get sends its params as a JSON body,
      # so a `params: { key: ... }` credential rides in the error's request body.
      # A Hash comes back as a Hash and a JSON object string as a JSON string;
      # anything else (form bodies, arrays, non-JSON text) is returned untouched.
      #
      # @param [Hash, String, nil] body
      #
      # @return [Hash, String, nil]
      #
      def redact_body(body)
        return redact_params(body) if body.is_a?(Hash)
        return body unless body.is_a?(String) && body.start_with?('{')

        parsed = JSON.parse(body)
        return body unless parsed.is_a?(Hash) && parsed.keys.any? { |name| sensitive_name?(name) }

        redact_params(parsed).to_json
      rescue JSON::ParserError
        body
      end

      #
      # redact_error_response - Faraday's ClientError/ServerError payload carries
      # both the response headers and the original request headers, so a consumer
      # that ships the raised error to Sentry or logs e.inspect would leak the
      # credentials this class otherwise redacts. Scrub both header sets, and
      # sensitive query params in the request's url, params and body, before the
      # error leaves the client, without disturbing status/body or the
      # headers' case-insensitive lookup (see redact_headers).
      #
      # @param [Hash] response a Faraday error response hash
      #
      # @return [Hash] a copy with request and response headers and sensitive
      #   request query params redacted
      #
      def redact_error_response(response)
        return response unless response.is_a?(Hash)

        redacted = response.dup
        redacted[:headers] = redact_headers(response[:headers]) if response.key?(:headers)
        if response[:request].is_a?(Hash)
          request = response[:request].merge(headers: redact_headers(response[:request][:headers]))
          request[:url] = redact_url(request[:url]) if request.key?(:url)
          request[:params] = redact_params(request[:params]) if request.key?(:params)
          request[:body] = redact_body(request[:body]) if request.key?(:body)
          redacted[:request] = request
        end
        redacted
      end

      #
      # status_error_message - The message for a 4xx/5xx, built from the status
      # alone. From Faraday 2.14 the error's own message appends
      # "for <METHOD> <url>", and a URL can carry a credential in its query
      # (Google Places sends key=). This keeps Faraday 2.9's wording, so the
      # message never holds the URL and stays one string per status for error
      # grouping, whichever Faraday version is installed.
      #
      # An error with no status keeps its own message. Faraday::TimeoutError is
      # a ServerError with no response, so a timeout lands here, and its message
      # is the adapter's text ("Timeout was reached"), never the URL. chowly-api
      # matches that text to classify Nash dispatch and POS timeouts.
      #
      # @param [Faraday::Error] error
      #
      # @return [String]
      #
      def status_error_message(error)
        return error.message if error.response_status.nil?

        "the server responded with status #{error.response_status}"
      end

      #
      # sanitize_proxy - Strip any inline credentials (user:pass@) from a proxy
      # before logging. Bright Data and other authenticated proxies carry their
      # credentials in the proxy URL's userinfo.
      #
      # @param [String, Faraday::ProxyOptions, nil] proxy
      #
      # @return [String] a loggable proxy string with credentials removed
      #
      def sanitize_proxy(proxy)
        return 'nil' if proxy.nil?

        proxy_str = proxy.respond_to?(:uri) ? proxy.uri.to_s : proxy.to_s
        proxy_str.sub(%r{://[^/@\s]+@}, "://#{REDACTED}@")
      end

  end
end
