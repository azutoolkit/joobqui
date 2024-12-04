module JoobQUI
  class LogChannel < Azu::Channel
    @@clients = [] of LogChannel

    def initialize(socket : HTTP::WebSocket)
      super
      @@clients << self
    end

    def on_connect
      puts "Client connected"
    end

    def on_message(message)
      LogChannel.broadcast(message)
    end

    def on_binary(binary)
      # Handle incoming binary messages if necessary
    end

    def on_ping(message)
      socket.pong(message)
    end

    def on_pong(message)
      # Handle pong responses if necessary
    end

    def on_close(code : HTTP::WebSocket::CloseCode?, message : String?)
      puts "Connection closed with code #{code} and message: #{message}"
      @@clients.delete(self)
    end

    # Broadcasts a message to all connected clients
    def self.broadcast(message : String)
      @@clients.each do |client|
        begin
          client.socket.send(message)
        rescue
          @@clients.delete(client)
        end
      end
    end
  end
end
