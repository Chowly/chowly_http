# frozen_string_literal: true

describe ChowlyHttp::Client do
  context 'tests ChowlyHttp client' do
    describe 'connection settings' do
      subject { described_class.new(verify_ssl: false) }

      let(:connection) { subject.send :get_connection, url: 'https://www.chowly.com' }

      it 'sets ssl verification false' do
        expect(connection.ssl.verify).to eq(false)
      end
    end

    describe 'send function' do
      let!(:resp) { subject.send :get_connection, url: 'https://www.chowly.com' }

      it 'with correct type' do
        expect(resp).to be_a_kind_of Faraday::Connection
      end

      it 'with correct headers' do
        expect(resp.headers).to eq('User-Agent' => 'Chowly', 'X-App-Env' => 'the_chowly', 'X-App-Name' => 'Chowly')
      end
    end

    describe 'parsing url without a port' do
      let(:resp) { subject.send :url_parts, url: 'https://www.chowly.com/test' }

      it 'with correct host' do
        expect(resp[0]).to eq 'https://www.chowly.com/'
      end

      it 'with correct path' do
        expect(resp[1]).to eq 'test'
      end
    end

    context 'parsing url with a port' do
      let(:resp) { subject.send :url_parts, url: 'https://www.chowly.com:8080/test' }

      it 'has a host' do
        expect(resp[0]).to eq 'https://www.chowly.com:8080/'
      end

      it 'has a path' do
        expect(resp[1]).to eq 'test'
      end
    end

    context 'making web requests: GET' do
      let(:resp) { subject.get(url: 'https://test/example.json') }

      it 'gets the chowly homepage' do
        expect(resp.env.body).to eq('fruit' => 'Apple', 'size' => 'Large', 'color' => 'Red')
      end

      it 'json should be auto parsed into a hash' do
        expect(resp.env.request_headers).to eq('Content-Type' => 'application/json', 'Accept-Encoding' => 'gzip,deflate')
      end
    end

    context 'making web requests: POST' do
      let(:resp) { subject.post(url: 'https://test/example') }

      it 'gets the chowly homepage' do
        expect(resp.body).to eq('response' => 'ok')
      end

      it 'json should be auto parsed into a hash' do
        expect(resp.status).to eq 200
      end
    end

    context 'handles http errors: 400' do
      let(:resp) { subject.get(url: 'https://fail/400') }

      it 'throws a bad request exception', :aggregate_failures do
        expect { resp }.to raise_error(ChowlyHttp::BadRequest) do |err|
          expect(err.status).to eq 400
        end
      end
    end

    context 'handles http errors: 401' do
      let(:resp) { subject.get(url: 'https://fail/401') }

      it 'throws a bad request exception', :aggregate_failures do
        expect { resp }.to raise_error(ChowlyHttp::Unauthorized) do |err|
          expect(err.status).to eq 401
        end
      end
    end

    context 'handles http errors: 404', :aggregate_failures do
      let(:resp) { subject.get(url: 'https://fail/404') }

      it 'throws a not found exception' do
        expect { resp }.to raise_error(ChowlyHttp::NotFound) do |err|
          expect(err.status).to eq 404
        end
      end
    end

    context 'handles http errors: 407' do
      let(:resp) { subject.get(url: 'https://fail/407') }

      it 'throws a proxy auth exception', :aggregate_failures do
        expect { resp }.to raise_error(ChowlyHttp::ProxyAuthenticationRequired) do |err|
          expect(err.status).to eq 407
        end
      end
    end

    context 'handles http errors: 500' do
      let(:resp) { subject.get(url: 'https://fail/500') }

      it 'throws a internal server error exception', :aggregate_failures do
        expect { resp }.to raise_error(ChowlyHttp::InternalServerError) do |err|
          expect(err.status).to eq 500
        end
      end
    end

    context 'handles http errors: 502' do
      let(:resp) { subject.get(url: 'https://fail/502') }

      it 'throws a bad gateway exception', :aggregate_failures do
        expect { resp }.to raise_error(ChowlyHttp::BadGateway) do |err|
          expect(err.status).to eq 502
        end
      end
    end

    context 'handles http errors: 462' do
      let(:resp) { subject.get(url: 'https://fail/462') }

      it 'throws a generic request exception', :aggregate_failures do
        expect { resp }.to raise_error(ChowlyHttp::Errors::ResponseCodeError) do |err|
          expect(err.status).to eq 462
        end
      end
    end

    context 'handles http redirect: 301' do
      let(:resp) { subject.get(url: 'https://redir/301') }

      it 'resp location is dest' do
        expect(resp.env.url.to_s).to eq 'https://dest/ok'
      end
    end

    context 'handles http redirect: 302' do
      let(:resp) { subject.get(url: 'https://redir/302') }

      it 'resp location is dest' do
        expect(resp.env.url.to_s).to eq 'https://dest/ok'
      end
    end

    context 'handles http redirect: 302 when follow_redirects is false' do
      let(:resp) { subject.get(url: 'https://redir/302', follow_redirects: false) }
      let(:body) { 'Redir 302' }

      it 'resp location is dest' do
        expect(resp.body).to eq(body)
      end
    end

    context 'handles http redirect: 302 POST' do
      let(:resp) { subject.post(url: 'https://redir/302', body: { resp: 'POST OK' }) }

      it 'resp location is dest' do
        expect(resp.body['resp']).to eq 'POST OK'
      end
    end

    describe 'sensitive data redaction (TEAM-14890)' do
      describe '#redact_headers' do
        subject { described_class.new }

        let(:headers) do
          {
            'Authorization' => 'Bearer super-secret',
            'Proxy-Authorization' => 'Basic super-secret',
            'MxAuthorization' => 'mx-secret',
            'X-Auth-Token' => 'x-auth-secret',
            'API-AUTHENTICATION' => 'revel-key:revel-secret',
            'X-Breadcrumb-Password' => 'breadcrumb-secret',
            'Api-Key' => 'api-secret',
            'X-Api-Key' => 'x-api-secret',
            'Cookie' => 'session=abc',
            'Set-Cookie' => 'session=abc',
            'X-Request-Token' => 'token-secret',
            'Content-Type' => 'application/json',
            'X-Trace-Id' => 'trace-123',
            'x-brd-error-code' => 'MENU_SYNC_FAILED'
          }
        end

        let(:redacted) { subject.send(:redact_headers, headers) }

        it 'redacts every sensitive header', :aggregate_failures do
          %w[
            Authorization Proxy-Authorization MxAuthorization X-Auth-Token
            API-AUTHENTICATION X-Breadcrumb-Password Api-Key X-Api-Key
            Cookie Set-Cookie X-Request-Token
          ].each do |name|
            expect(redacted[name]).to eq('[REDACTED]')
          end
        end

        it 'preserves non-sensitive headers, including x-brd-error-code for Datadog monitor 328681408', :aggregate_failures do
          expect(redacted['Content-Type']).to eq('application/json')
          expect(redacted['X-Trace-Id']).to eq('trace-123')
          expect(redacted['x-brd-error-code']).to eq('MENU_SYNC_FAILED')
        end

        it 'never leaks a secret value anywhere in the result' do
          expect(redacted.values.join(' ')).not_to include('secret')
        end

        it 'is resilient to a nil headers payload' do
          expect(subject.send(:redact_headers, nil)).to be_nil
        end

        context "with Faraday's case-insensitive headers, as a response carries them" do
          let(:faraday_headers) do
            Faraday::Utils::Headers.new.tap do |h|
              h.parse("HTTP/1.1 429 Too Many Requests\r\nretry-after: 7\r\nset-cookie: session=abc\r\n")
            end
          end

          let(:redacted) { subject.send(:redact_headers, faraday_headers) }

          it 'returns the same case-insensitive type, so a title-cased lookup still finds a lowercase header', :aggregate_failures do
            expect(redacted).to be_a(Faraday::Utils::Headers)
            # The stored name stays exactly what the server sent; the lookup is what is case-insensitive.
            expect(redacted.keys).to include('retry-after')
            expect(redacted['Retry-After']).to eq('7')
            expect(redacted.fetch('RETRY-AFTER')).to eq('7')
          end

          it 'still redacts sensitive values, under any spelling of the name', :aggregate_failures do
            expect(redacted['Set-Cookie']).to eq('[REDACTED]')
            expect(redacted['set-cookie']).to eq('[REDACTED]')
            expect(redacted.values.join(' ')).not_to include('session=abc')
          end

          it 'does not modify the headers it was given' do
            redacted
            expect(faraday_headers['Set-Cookie']).to eq('session=abc')
          end
        end

        it 'returns a plain Hash for a plain Hash' do
          expect(redacted).to be_an_instance_of(Hash)
        end
      end

      describe '#sanitize_proxy' do
        subject { described_class.new }

        it 'strips inline credentials from a proxy url' do
          expect(subject.send(:sanitize_proxy, 'http://brd-customer-x:PASSWORD@brd.superproxy.io:22225'))
            .to eq('http://[REDACTED]@brd.superproxy.io:22225')
        end

        it 'leaves a credential-free proxy url unchanged' do
          expect(subject.send(:sanitize_proxy, 'http://brd.superproxy.io:22225'))
            .to eq('http://brd.superproxy.io:22225')
        end

        it 'returns the nil placeholder when there is no proxy' do
          expect(subject.send(:sanitize_proxy, nil)).to eq('nil')
        end
      end

      describe 'logging through a real request' do
        let(:log_entries) { [] }

        let(:recording_logger) do
          Class.new do
            def initialize(sink)
              @sink = sink
            end

            def info(*args, **kwargs)
              @sink << (kwargs.empty? ? { message: args.first } : kwargs)
            end

            def method_missing(*); end

            def respond_to_missing?(*)
              true
            end
          end.new(log_entries)
        end

        let(:logged_tags) { log_entries.flat_map { |e| e[:tags] || [] } }

        def message_for(tag)
          entry = log_entries.find { |e| (e[:tags] || []).include?(tag) }
          entry && entry[:message]
        end

        context 'with debug disabled (default)' do
          let(:client) { described_class.new(logger: recording_logger) }

          before do
            client.get(
              url: 'https://test/example.json',
              headers: { 'Authorization' => 'Bearer secret-token', 'X-Api-Key' => 'api-secret' }
            )
          end

          it 'redacts sensitive request headers before logging', :aggregate_failures do
            headers = message_for('HEADERS')
            expect(headers['Authorization']).to eq('[REDACTED]')
            expect(headers['X-Api-Key']).to eq('[REDACTED]')
            expect(headers['Content-Type']).to eq('application/json')
          end

          it 'does not log the request body at INFO' do
            expect(logged_tags).not_to include('BODY')
          end

          it 'does not log the response body at INFO' do
            expect(logged_tags).not_to include('RESP BODY')
          end

          it 'still logs the (redacted) response headers' do
            expect(logged_tags).to include('RESP HEADERS')
          end
        end

        context 'with debug enabled' do
          let(:client) { described_class.new(logger: recording_logger, debug: true) }

          before { client.get(url: 'https://test/example.json') }

          it 'opts back into request and response body logging', :aggregate_failures do
            expect(logged_tags).to include('BODY')
            expect(logged_tags).to include('RESP BODY')
          end
        end

        context "with debug enabled, Faraday's own logger must not leak credentials to STDOUT" do
          let(:captured_stdout) { StringIO.new }
          let(:client) { described_class.new(logger: recording_logger, debug: true) }

          before do
            stub_const('STDOUT', captured_stdout)
            client.get(
              url: 'https://test/example.json',
              headers: { 'Authorization' => 'Bearer faraday-leak-canary' }
            )
          end

          it 'redacts the bearer on the Faraday header dump line', :aggregate_failures do
            output = captured_stdout.string
            expect(output).not_to include('faraday-leak-canary')
            expect(output).to include('[REDACTED]')
          end
        end
      end

      describe 'raised errors never carry credentials' do
        let(:null_logger) do
          Class.new do
            def info(*args, **kwargs); end

            def method_missing(*); end

            def respond_to_missing?(*)
              true
            end
          end.new
        end

        subject { described_class.new(logger: null_logger) }

        def error_from(url)
          subject.get(url: url, headers: { 'Authorization' => 'Bearer error-leak-canary' })
          nil
        rescue ChowlyHttp::Errors::ResponseCodeError => e
          e
        end

        it 'redacts the request Authorization on a 4xx error (ClientError path)', :aggregate_failures do
          err = error_from('https://fail/401')
          expect(err).to be_a(ChowlyHttp::Unauthorized)
          expect(err.response[:request][:headers]['Authorization']).to eq('[REDACTED]')
          expect(err.response[:request][:headers].to_s).not_to include('error-leak-canary')
        end

        it 'redacts the request Authorization on a 5xx error (ServerError path)', :aggregate_failures do
          err = error_from('https://fail/500')
          expect(err).to be_a(ChowlyHttp::InternalServerError)
          expect(err.response[:request][:headers]['Authorization']).to eq('[REDACTED]')
          expect(err.response[:request][:headers].to_s).not_to include('error-leak-canary')
        end
      end

      # chowly-api#3636: from Faraday 2.14 the error message appends "for <METHOD> <url>", and some
      # integrations (Google Places) send their key in the URL's query.
      describe 'error messages never carry the request URL' do
        let(:log_entries) { [] }

        let(:recording_logger) do
          Class.new do
            def initialize(sink)
              @sink = sink
            end

            def info(*args, **kwargs)
              @sink << (kwargs.empty? ? { message: args.first } : kwargs)
            end

            def method_missing(*); end

            def respond_to_missing?(*)
              true
            end
          end.new(log_entries)
        end

        subject { described_class.new(logger: recording_logger) }

        def error_from(url)
          subject.get(url: url)
          nil
        rescue ChowlyHttp::Errors::ResponseCodeError => e
          e
        end

        def error_message_log
          log_entries.find { |e| (e[:tags] || []).include?('ERROR MESSAGE') }&.fetch(:message)
        end

        # A mapped status (500-511) is re-wrapped by Exceptions.raise_error, which keeps only the
        # response, so the status message survives only for an unmapped 5xx such as Cloudflare's 520.
        it 'keeps the URL and its query out of an unmapped 5xx message (ServerError path)', :aggregate_failures do
          err = error_from('https://fail/520?key=url-leak-secret')
          expect(err.message).not_to include('url-leak-secret')
          expect(err.message).to eq('the server responded with status 520 | Error 520')
        end

        it 'keeps the URL and its query out of a mapped 5xx message', :aggregate_failures do
          err = error_from('https://fail/503?key=url-leak-secret')
          expect(err).to be_a(ChowlyHttp::ServiceUnavailable)
          expect(err.message).to eq('Error 503')
        end

        it 'keeps the URL and its query out of the logged 4xx message (ClientError path)', :aggregate_failures do
          err = error_from('https://fail/404?key=url-leak-secret')
          expect(err).to be_a(ChowlyHttp::NotFound)
          expect(err.message).not_to include('url-leak-secret')
          expect(error_message_log).to eq('the server responded with status 404')
        end

        it "redacts a sensitive query param in the raised error's request url and params", :aggregate_failures do
          err = error_from('https://fail/404?key=url-leak-secret&page=2')
          request = err.response[:request]
          expect(err.response.inspect).not_to include('url-leak-secret')
          expect(request[:url]).to be_a(URI::Generic)
          expect(request[:url].to_s).to eq('https://fail/404?key=%5BREDACTED%5D&page=2')
          expect(request[:params]).to eq('key' => '[REDACTED]', 'page' => '2')
        end

        it 'redacts a sensitive query param in the STARTED log line, and leaves the rest of the url as sent', :aggregate_failures do
          error_from('https://fail/404?key=url-leak-secret&page=2')
          error_from('https://fail/404?page=2&q=a+b')
          started = log_entries.select { |e| (e[:tags] || []).include?('STARTED') }.map { |e| e[:message] }
          expect(started).to eq(['GET "https://fail/404?key=%5BREDACTED%5D&page=2"', 'GET "https://fail/404?page=2&q=a+b"'])
        end

        # Faraday::TimeoutError is a ServerError with no response. chowly-api reads the adapter's
        # "Timeout was reached" (Deliveries::DispatchFailure, Orders::PosError), so a timeout keeps it.
        it "keeps a timeout's own message, which carries no URL", :aggregate_failures do
          stub_request(:get, %r{https://slow/}).to_timeout
          err = error_from('https://slow/path?key=url-leak-secret')
          expect(err).to be_a(ChowlyHttp::Errors::ResponseCodeError)
          expect(err.message).to start_with('Timeout was reached')
          expect(err.message).not_to include('url-leak-secret')
        end

        # Raised inside `rescue Faraday::...`, the error would otherwise take faraday's own error as its
        # cause, whose message carries the full URL from faraday 2.14, and AppSignal reports causes.
        it 'raises a 4xx with no cause (ClientError path)', :aggregate_failures do
          err = error_from('https://fail/404?key=url-leak-secret')
          expect(err).to be_a(ChowlyHttp::NotFound)
          expect(err.cause).to be_nil
        end

        it 'raises a mapped 5xx with no cause' do
          expect(error_from('https://fail/503?key=url-leak-secret').cause).to be_nil
        end

        it 'raises an unmapped 5xx with no cause (ServerError path)' do
          expect(error_from('https://fail/520?key=url-leak-secret').cause).to be_nil
        end

        it 'raises a timeout with no cause' do
          stub_request(:get, %r{https://slow/}).to_timeout
          expect(error_from('https://slow/path?key=url-leak-secret').cause).to be_nil
        end

        it 'raises a connection failure with no cause' do
          stub_request(:get, %r{https://refused/}).to_raise(Faraday::ConnectionFailed.new('Failed to connect'))
          expect(error_from('https://refused/path?key=url-leak-secret').cause).to be_nil
        end

        # Chowly/chowly_http#6: a connection failure is its own class, still shaped like the old fake 407.
        describe 'a connection failure' do
          def failure_from(message)
            stub_request(:get, %r{https://refused/}).to_raise(Faraday::ConnectionFailed.new(message))
            error_from('https://refused/path?code=url-leak-secret')
          end

          it 'raises ChowlyHttp::ConnectionFailed, still a 407 ProxyAuthenticationRequired with no body', :aggregate_failures do
            err = failure_from("Couldn't connect to server")
            expect(err).to be_a(ChowlyHttp::ConnectionFailed)
            expect(err).to be_a(ChowlyHttp::ProxyAuthenticationRequired)
            expect(err).to be_a(ChowlyHttp::Errors::ResponseCodeError)
            expect(err.status).to eq 407
            expect(err.response).to eq(status: 407)
            expect(err.response).not_to have_key(:body)
          end

          it 'names the failure in its message', :aggregate_failures do
            err = failure_from("Couldn't connect to server")
            expect(err.message).to eq("Faraday::ConnectionFailed: Couldn't connect to server")
          end

          it 'keeps a trailing "for <METHOD> <url>" and any URL out of its message', :aggregate_failures do
            err = failure_from('Connection reset by peer for POST https://example.test/x?code=url-leak-secret')
            expect(err.message).to eq('Faraday::ConnectionFailed: Connection reset by peer')

            err = failure_from('Failed to open https://example.test/x?code=url-leak-secret (refused)')
            expect(err.message).to eq('Faraday::ConnectionFailed: Failed to open [URL] (refused)')
            expect(err.message).not_to include('url-leak-secret')
          end

          it 'falls back to the failure name when the reason is blank or only the request', :aggregate_failures do
            expect(failure_from('').message).to eq('Faraday::ConnectionFailed')
            expect(failure_from('for GET https://example.test/x?code=url-leak-secret').message).to eq('Faraday::ConnectionFailed')
          end

          it 'logs COMPLETED as a connection failure, not a 407', :aggregate_failures do
            failure_from("Couldn't connect to server")
            completed = log_entries.select { |e| (e[:tags] || []).include?('COMPLETED') }.map { |e| e[:message] }
            expect(completed.size).to eq 1
            expect(completed.first).to start_with('Connection failed in ')
            expect(completed.first).not_to include('407')
          end

          it 'leaves a real proxy 407 (a response with a body) as a plain ProxyAuthenticationRequired', :aggregate_failures do
            err = error_from('https://fail/407')
            expect(err).to be_a(ChowlyHttp::ProxyAuthenticationRequired)
            expect(err).not_to be_a(ChowlyHttp::ConnectionFailed)
            expect(err.body).to eq 'Error 407'
          end

          it 'leaves a timeout as a timeout' do
            stub_request(:get, %r{https://slow/}).to_timeout
            expect(error_from('https://slow/path')).not_to be_a(ChowlyHttp::ConnectionFailed)
          end
        end

        # #get sends its params as a JSON body, so a params credential rides in the error's request body.
        it "redacts a sensitive key in the raised error's request body", :aggregate_failures do
          err = begin
            subject.get(url: 'https://fail/404', params: { key: 'body-leak-secret', page: 2 })
            nil
          rescue ChowlyHttp::Errors::ResponseCodeError => e
            e
          end
          expect(err.response.inspect).not_to include('body-leak-secret')
          expect(JSON.parse(err.response[:request][:body])).to eq('key' => '[REDACTED]', 'page' => 2)
        end

        it 'redacts it on an unmapped 5xx too (ServerError path)' do
          err = error_from('https://fail/520?key=url-leak-secret')
          expect(err.response.inspect).not_to include('url-leak-secret')
        end
      end

      # A raised error's headers must stay case-insensitive after redaction: Toast answers a 429 with
      # a lowercase `retry-after`, and its clients read e.headers['Retry-After'] to know how long to
      # wait. Driven through Faraday's test adapter rather than WebMock, because WebMock title-cases
      # stubbed header names and would hide the bug.
      describe 'raised errors keep case-insensitive headers' do
        let(:null_logger) do
          Class.new do
            def info(*args, **kwargs); end

            def method_missing(*); end

            def respond_to_missing?(*)
              true
            end
          end.new
        end

        let(:stubs) { Faraday::Adapter::Test::Stubs.new }

        # Mirrors the middleware get_connection installs, minus the real adapter.
        let(:connection) do
          Faraday.new(url: 'https://toast.example.test/') do |conn|
            conn.response :json, content_type: /\bjson(Camel)?/
            conn.response :raise_error
            conn.adapter :test, stubs
          end
        end

        subject { described_class.new(logger: null_logger) }

        def error_from(url)
          subject.get(url: url, headers: { 'Authorization' => 'Bearer header-leak-canary' })
          nil
        rescue ChowlyHttp::Errors::ResponseCodeError => e
          e
        end

        before { allow(subject).to receive(:get_connection).and_return(connection) }

        it 'reads a lowercase retry-after off a 429 with any spelling of the name', :aggregate_failures do
          stubs.get('/menus/v2/menus') { [429, { 'retry-after' => '7', 'set-cookie' => 'session=abc' }, 'slow down'] }

          err = error_from('https://toast.example.test/menus/v2/menus')

          expect(err).to be_a(ChowlyHttp::TooManyRequests)
          # Not vacuous: the header really is stored under its lowercase name.
          expect(err.headers.keys).to include('retry-after')
          expect(err.headers['Retry-After']).to eq('7')
          expect(err.headers['Set-Cookie']).to eq('[REDACTED]')
          expect(err.headers.to_s).not_to include('session=abc')
        end

        it "keeps the request headers case-insensitive and redacted too", :aggregate_failures do
          stubs.get('/menus/v2/menus') { [429, { 'retry-after' => '7' }, 'slow down'] }

          request_headers = error_from('https://toast.example.test/menus/v2/menus').response[:request][:headers]

          expect(request_headers).to be_a(Faraday::Utils::Headers)
          expect(request_headers['authorization']).to eq('[REDACTED]')
          expect(request_headers.to_s).not_to include('header-leak-canary')
        end

        it 'keeps them case-insensitive on a 5xx (ServerError path)', :aggregate_failures do
          stubs.get('/menus/v2/menus') { [503, { 'retry-after' => '30' }, 'down'] }

          err = error_from('https://toast.example.test/menus/v2/menus')

          expect(err).to be_a(ChowlyHttp::ServiceUnavailable)
          expect(err.headers.keys).to include('retry-after')
          expect(err.headers['Retry-After']).to eq('30')
        end
      end
    end
  end
end
