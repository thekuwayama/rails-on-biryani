require "test_helper"
require "open3"
require "rackup/handler/biryani"

# Talks to the handler over HTTP/2 with curl. Rack::Lint checks both sides of the Rack protocol.
class Rackup::Handler::BiryaniTest < ActiveSupport::TestCase
  APP = Ractor.shareable_proc do |env|
    app = lambda do |e|
      next [ 204, { "x-head" => "1" }, [] ] if e["REQUEST_METHOD"] == "HEAD"

      input = e["rack.input"].read
      case e["PATH_INFO"]
      when "/env"
        body = e.select { |_, v| v.is_a?(String) }.to_json
        [ 200, { "content-type" => "application/json" }, [ body ] ]
      when "/cookies"
        [ 200, { "content-type" => "text/plain", "set-cookie" => [ "a=1", "b=2" ] }, [ "日本", "語" ] ]
      when "/size"
        [ 200, { "content-type" => "text/plain" }, [ "#{input.bytesize} #{input.sum}" ] ]
      else
        [ 200, { "content-type" => "text/plain" }, [ input ] ]
      end
    end
    Rack::Lint.new(app).call(env)
  end

  setup do
    @port = TCPServer.open("127.0.0.1", 0) { |s| s.addr[1] }
    @server = Thread.new { Rackup::Handler::Biryani.run(APP, Host: "127.0.0.1", Port: @port) }
    @server.report_on_exception = false
    50.times { TCPSocket.new("127.0.0.1", @port).close; break } rescue (sleep 0.05; retry)
  end

  teardown { @server.kill }

  test "request" do
    env = JSON.parse(curl("/env?q=%E3%83%AB", "-H", "x-a: 1", "-H", "x-a: 2", "-H", "x_forwarded_for: 6.6.6.6",
                          "-H", "content-type: text/plain", "-d", "x"))
    assert_equal "POST", env["REQUEST_METHOD"]
    assert_equal "q=%E3%83%AB", env["QUERY_STRING"]
    assert_equal "1, 2", env["HTTP_X_A"]
    assert_equal "text/plain", env["CONTENT_TYPE"]
    assert_equal "127.0.0.1:#{@port}", env["HTTP_HOST"]
    assert_not env.key?("HTTP_X_FORWARDED_FOR")
  end

  test "several cookies and a multibyte body" do
    response = curl("/cookies", "-i")
    assert_equal [ "a=1", "b=2" ], response.scan(/^set-cookie: (.*?)\r$/).flatten
    assert response.end_with?("日本語")
  end

  test "HEAD has no content" do
    assert_equal "204 0", curl("/cookies", "-I", "-o", File::NULL, "-w", "%{http_code} %{size_download}")
  end

  test "large request and response" do
    data = "ルビー" * 100_000
    assert_equal "#{data.bytesize} #{data.b.sum}", curl("/size", "--data-binary", "@-", stdin: data)
    assert_equal data, curl("/echo", "--data-binary", "@-", stdin: data)
  end

  test "an app that can't be shared" do
    app = []
    assert_raises(ArgumentError) { Rackup::Handler::Biryani.run(->(_) { app }) }
  end

  private

  def curl(path, *args, stdin: "")
    url = "http://127.0.0.1:#{@port}#{path}"
    out, = Open3.capture2("curl", "-s", "-m", "10", "--http2-prior-knowledge", *args, url, stdin_data: stdin)
    out.force_encoding(Encoding::UTF_8)
  end
end
