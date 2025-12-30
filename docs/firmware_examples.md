# Firmware examples for advertising `_cardflex._tcp`

This file contains short examples to help your device advertise an mDNS/DNS-SD service `_cardflex._tcp` and expose an HTTP endpoint.

## ESP32 (Arduino)

```cpp
#include <WiFi.h>
#include <ESPmDNS.h>
#include <WebServer.h>

const char* ssid = "your-ssid";
const char* pass = "your-password";

WebServer server(80);

void handleReceive() {
  if (server.method() == HTTP_POST) {
    String body = server.arg("plain");
    // process JSON body
    server.send(200, "application/json", "{\"status\":\"ok\"}");
  } else {
    server.send(405);
  }
}

void setup() {
  Serial.begin(115200);
  WiFi.begin(ssid, pass);
  while (WiFi.status() != WL_CONNECTED) delay(500);

  if (!MDNS.begin("cardflex-device")) {
    Serial.println("Error starting mDNS");
  }
  // Advertise _cardflex._tcp on port 80
  MDNS.addService("_cardflex", "_tcp", 80);

  server.on("/api/receive", HTTP_POST, handleReceive);
  server.begin();
}

void loop() {
  server.handleClient();
}
```

## Linux / Raspberry Pi (avahi)

Install `avahi-daemon` and publish a service using `avahi-publish-service`:

```bash
# advertise service example
avahi-publish-service "CardFlex" _cardflex._tcp 8080 txtvers=1 model=devkit id=abcd1234 &
```

Then run a small HTTP server (Python example):

```python
from http.server import BaseHTTPRequestHandler, HTTPServer
import json

class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get('content-length', 0))
        body = self.rfile.read(length)
        data = json.loads(body)
        print('Received', data)
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(json.dumps({'status':'ok'}).encode())

if __name__ == '__main__':
    server = HTTPServer(('0.0.0.0', 8080), Handler)
    server.serve_forever()
```

## TXT records

Use TXT records to publish metadata (model, id, capabilities). Example TXT entries:

- `model=cardflex-v1`
- `id=abcd1234`
- `http=/api/receive`

Your mobile app will read these fields and display device info to the user.

---

If you want, I can also add a minimal firmware repo skeleton or CI examples for building and testing the device firmware.
