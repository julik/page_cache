# frozen_string_literal: true

require "socket"

# Serves one String over HTTP with `Range:` support the way object stores do, and counts the requests
class RangeServer
  attr_reader :requests

  def initialize(body)
    @body = body.b
    @requests = Queue.new
    @server = TCPServer.new("127.0.0.1", 0)
    @thread = Thread.new { loop { serve(@server.accept) } }
  end

  def url
    "http://127.0.0.1:#{@server.addr[1]}/object"
  end

  def request_count
    @requests.size
  end

  def stop
    @thread.kill
    @server.close
  end

  private

  def serve(socket)
    headers = {}
    socket.gets # request line
    while (line = socket.gets) && line != "\r\n"
      name, value = line.split(":", 2)
      headers[name.downcase] = value.strip
    end
    @requests << headers["range"]

    status, extra, body = respond_to_range(headers["range"])
    socket.write("HTTP/1.1 #{status}\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n#{extra}\r\n")
    socket.write(body)
  ensure
    socket.close
  end

  def respond_to_range(range)
    first, last = range&.match(/\Abytes=(\d+)-(\d*)\z/)&.captures&.map { it.empty? ? nil : Integer(it) }
    last = [last || @body.bytesize - 1, @body.bytesize - 1].min if first
    # An unparseable or backwards range is ignored, as RFC 9110 has it
    return ["200 OK", "", @body] if first.nil? || last < first && first < @body.bytesize
    return ["416 Range Not Satisfiable", "Content-Range: bytes */#{@body.bytesize}\r\n", ""] if first >= @body.bytesize

    ["206 Partial Content", "Content-Range: bytes #{first}-#{last}/#{@body.bytesize}\r\n", @body.byteslice(first..last)]
  end
end
