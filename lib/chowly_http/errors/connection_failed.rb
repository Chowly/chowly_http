# frozen_string_literal: true

module ChowlyHttp
  # A request that got no HTTP answer at all: Faraday::ConnectionFailed (refused, reset, DNS, TLS).
  #
  # Callers used to see this as a ProxyAuthenticationRequired with a made-up `{ status: 407 }` and an
  # empty message, and could only guess "the connection failed" from the 407 (Chowly/chowly_http#6).
  # This class names it. It still IS a ProxyAuthenticationRequired with status 407 and a response with
  # no :body key, so every caller that matches on those keeps working while chowly-api moves onto
  # `is_a?(ChowlyHttp::ConnectionFailed)`. Drop the 407 parentage once nothing reads it.
  #
  # A reset can come after the request went out, so the outcome is unknown, not "nothing was sent".
  class ConnectionFailed < ProxyAuthenticationRequired

    STATUS = 407
    FAILURE_NAME = 'Faraday::ConnectionFailed'

    # From faraday 2.14 an error message can end "for <METHOD> <url>" (chowly-api#3636). The
    # adapters' connection messages do not today, but the URL must never reach a raised error.
    TRAILING_REQUEST = /\s*\bfor\s+[A-Z]+\s+\S+\s*\z/
    URL = %r{\b[a-z][a-z0-9+.-]*://\S+}i

    # @param error [Faraday::ConnectionFailed]
    # @return [ChowlyHttp::ConnectionFailed]
    def self.from(error)
      new(reason_for(error), STATUS).tap { |failed| failed.response = { status: STATUS } }
    end

    # @return [String] "Faraday::ConnectionFailed: <adapter reason>", URL removed
    def self.reason_for(error)
      reason = error.message.to_s.sub(TRAILING_REQUEST, '').gsub(URL, '[URL]').strip
      reason.empty? ? FAILURE_NAME : "#{FAILURE_NAME}: #{reason}"
    end

    # ResponseCodeError#message appends " | <body>"; there is no body, so the reason alone.
    def message
      __message.to_s
    end

  end
end
