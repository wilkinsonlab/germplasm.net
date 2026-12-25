# A one-connection-at-a-time HTTP server on localhost: records each request's
# headers and sends the answer given, so the real Net::HTTP code is tested.
class TinyServer
  attr_reader :requests

  def initialize(&answer)
    require 'socket'
    @server = TCPServer.new('127.0.0.1', 0)
    @requests = []
    @thread = Thread.new do
      loop do
        client = @server.accept
        headers = {}
        client.gets # request line
        while (line = client.gets) && line != "\r\n"
          name, value = line.split(':', 2)
          headers[name.downcase] = value.strip
        end
        @requests << headers
        client.write(answer.call(headers))
        client.close
      end
    end
  end

  def url = "http://127.0.0.1:#{@server.addr[1]}/map.tif"

  def stop
    @thread.kill
    @server.close
  end
end
