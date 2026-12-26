# frozen_string_literal: true

require "biryani"
require "rackup/handler"
require "socket"
require "stringio"

module Rackup
  module Handler
    # `bin/rails server -u biryani`
    #
    # biryani calls the app from one Ractor per HTTP/2 stream, so the app must be Ractor-shareable.
    module Biryani
      # Connection-specific fields, which HTTP/2 forbids.
      CONNECTION_FIELDS = %w[connection keep-alive proxy-connection transfer-encoding upgrade].freeze
      DEFAULT_PORTS = { "http" => 80, "https" => 443 }.freeze

      def self.run(app, **options)
        app.ractorize! if app.respond_to?(:ractorize!) && !Ractor.shareable?(app)
        raise ArgumentError, "biryani requires a Ractor-shareable Rack app" unless Ractor.shareable?(app)

        socket = TCPServer.new(options[:Host] || "127.0.0.1", options[:Port] || 8888)
        server = ::Biryani::Server.new(handler(app))
        yield server if block_given?
        server.run(socket)
      end

      def self.handler(app)
        Ractor.shareable_proc { |req, res| Biryani.call(app, req, res) }
      end

      def self.valid_options
        { "Host=HOST" => "Hostname to listen on (default: 127.0.0.1)", "Port=PORT" => "Port to listen on (default: 8888)" }
      end

      # @param app [#call]
      # @param req [Biryani::HTTP::Request]
      # @param res [Biryani::HTTP::Response]
      def self.call(app, req, res)
        status, fields, body = app.call(env(req))
        res.status = status
        res.fields = response_fields(fields)
        content = read(body) # A HEAD response has no content, but its body must be closed as well.
        res.content = req.method.to_s.casecmp?("HEAD") ? "" : content
      end

      def self.env(req)
        uri = req.uri
        env = {
          "REQUEST_METHOD" => req.method.to_s.upcase,
          "SCRIPT_NAME" => "",
          "PATH_INFO" => uri.path.empty? ? "/" : uri.path,
          "QUERY_STRING" => uri.query || "",
          "SERVER_NAME" => uri.host,
          "SERVER_PORT" => uri.port.to_s,
          "SERVER_PROTOCOL" => "HTTP/2",
          "HTTP_HOST" => uri.port == DEFAULT_PORTS[uri.scheme] ? uri.host : "#{uri.host}:#{uri.port}",
          "REMOTE_ADDR" => "127.0.0.1",
          "rack.url_scheme" => uri.scheme,
          "rack.input" => StringIO.new(req.content.b),
          "rack.errors" => $stderr
        }
        req.fields.each do |name, values|
          # x_forwarded_for would become the same key as x-forwarded-for, which proxies set or remove.
          next if name.include?("_") || name == "host"

          key = name.upcase.tr("-", "_")
          key = "HTTP_#{key}" unless %w[CONTENT_TYPE CONTENT_LENGTH].include?(key)
          env[key] = values.join(", ")
        end
        env
      end

      def self.response_fields(fields)
        fields.reject { |name, _| name.start_with?("rack.") || CONNECTION_FIELDS.include?(name) }
              .transform_values { |value| Array(value) }
      end

      def self.read(body)
        raise NotImplementedError, "streaming bodies are not supported" unless body.respond_to?(:each)

        content = "".b
        body.each { |chunk| content << chunk.b }
        content
      ensure
        body.close if body.respond_to?(:close)
      end
    end

    register :biryani, Biryani
  end
end

require_relative "biryani/railtie" if defined?(Rails::Railtie) && !Rails.application&.initialized?
