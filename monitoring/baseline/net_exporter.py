import http.server, socketserver

def read_metrics():
    lines = []
    # 1. Débit réseau (octets et paquets émis/reçus sur eth1)
    with open("/proc/net/dev") as f:
        for line in f:
            if "eth1" in line:
               parts = line.split(":")[1].split()
               rx_bytes, rx_packets = parts[0], parts[1]
               tx_bytes, tx_packets = parts[8], parts[9]
               lines.append(f'baseline_network_receive_bytes_total{{interface="eth1"}} {rx_bytes}')
               lines.append(f'baseline_network_transmit_bytes_total{{interface="eth1"}} {tx_bytes}')

               lines.append(f'baseline_network_receive_packets_total{{interface="eth1"}} {rx_packets}')

               lines.append(f'baseline_network_transmit_packets_total{{interface="eth1"}} {tx_packets}')
    # 2. Connexions TCP actives (ESTABLISHED = 01, LISTEN = 0A)
    established = 0
    listen = 0
    with open("/proc/net/tcp") as f:
         next(f)
         for line in f:
             state = line.split()[3]
             if state == "01":
                 established += 1
             elif state == "0A":
                listen += 1
    lines.append(f'baseline_tcp_connections_established {established}')
    lines.append(f'baseline_tcp_sockets_listening {listen}')
    return "\n" .join(lines) + "\n"

class Handler(http.server.BaseHTTPRequestHandler):
   def do_GET(self):
       if self.path == "/metrics":
           body = read_metrics().encode()
           self.send_response(200)
           self.send_header("Content-Type", "text/plain; version=0.0.4")
           self.send_header("Content-Length", str(len(body)))
           self.end_headers()
           self.wfile.write(body)
       else: 
          self.send_response(404)
          self.end_headers()
   def log_message(self, format, *args):
       pass

with socketserver.TCPServer(("0.0.0.0", 9100), Handler) as httpd:
    httpd.serve_forever()
