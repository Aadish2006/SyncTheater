import Darwin
import Foundation

/// Lightweight local HTTP/1.1 file server that lets friends download SyncTheater.apk
/// directly over Wi-Fi from their phone's browser / camera QR scan (default port 9001).
public final class ApkHttpServer: @unchecked Sendable {
  private let requestedPort: UInt16
  public private(set) var boundPort: UInt16 = 0
  private let lock = NSLock()
  private var apkUrl: URL?
  private var listenFd: Int32 = -1
  private var isRunning = false
  private let acceptQueue = DispatchQueue(label: "synctheater.apk.http.accept", qos: .utility)

  public init(port: UInt16 = 9001, apkUrl: URL? = nil) {
    self.requestedPort = port
    self.apkUrl = apkUrl
  }

  public func setApkUrl(_ url: URL?) {
    lock.lock()
    apkUrl = url
    lock.unlock()
  }

  public func currentApkSizeBytes() -> Int64? {
    lock.lock()
    let url = apkUrl
    lock.unlock()
    guard let url else { return nil }
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    return attrs?[.size] as? Int64
  }

  public func start() throws {
    lock.lock()
    if isRunning {
      lock.unlock()
      return
    }
    lock.unlock()

    let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
    guard fd >= 0 else {
      throw UdpServerError.socketCreateFailed(errno)
    }

    var reuse: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = requestedPort.bigEndian
    addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

    let bindRes = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
        bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindRes == 0 else {
      let err = errno
      close(fd)
      throw UdpServerError.bindFailed(err)
    }

    guard listen(fd, 16) == 0 else {
      let err = errno
      close(fd)
      throw UdpServerError.bindFailed(err)
    }

    var boundAddr = sockaddr_in()
    var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
        getsockname(fd, saPtr, &boundLen)
      }
    }

    lock.lock()
    listenFd = fd
    boundPort = UInt16(bigEndian: boundAddr.sin_port)
    isRunning = true
    lock.unlock()

    acceptQueue.async { [weak self] in
      self?.acceptLoop(listenFd: fd)
    }
  }

  public func stop() {
    lock.lock()
    let fd = listenFd
    listenFd = -1
    isRunning = false
    lock.unlock()
    if fd >= 0 {
      shutdown(fd, SHUT_RDWR)
      close(fd)
    }
  }

  private func acceptLoop(listenFd: Int32) {
    while true {
      var clientAddr = sockaddr_in()
      var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
      let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
          accept(listenFd, saPtr, &clientLen)
        }
      }
      if clientFd < 0 {
        break
      }
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        self?.handleClient(clientFd)
      }
    }
  }

  private func handleClient(_ fd: Int32) {
    defer { close(fd) }

    var nosig: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))

    var reqBuf = [UInt8](repeating: 0, count: 2048)
    let n = recv(fd, &reqBuf, reqBuf.count, 0)
    guard n > 0 else { return }

    let reqStr = String(decoding: reqBuf[0 ..< n], as: UTF8.self)
    let firstLine = reqStr.split(separator: "\r\n", maxSplits: 1).first ?? ""
    let parts = firstLine.split(separator: " ")
    let rawPath = parts.count >= 2 ? String(parts[1]) : "/"
    let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

    lock.lock()
    let currentUrl = apkUrl
    lock.unlock()

    guard let apkFile = currentUrl, FileManager.default.fileExists(atPath: apkFile.path) else {
      sendText(fd, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: "SyncTheater.apk is not bundled yet.")
      return
    }

    if path == "/" || path == "/index.html" {
      let bytes = currentApkSizeBytes() ?? 0
      let mb = String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
      let html = """
      <!doctype html>
      <html>
      <head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Get SyncTheater Android</title>
        <style>
          body{margin:0;font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#283C3E;color:#fff;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:20px}
          .card{background:#fff;color:#1D2E30;max-width:400px;width:100%;border-radius:24px;padding:28px;box-shadow:0 12px 32px rgba(0,0,0,.22)}
          h1{margin:0 0 8px;font-family:Georgia,serif;font-size:26px}
          p{color:#607476;font-size:14px;line-height:1.5}
          .btn{display:block;text-align:center;background:#4F8E57;color:#fff;text-decoration:none;font-weight:700;padding:15px 18px;border-radius:14px;margin:18px 0 12px;font-size:16px}
          .tip{background:#F6F8F7;border-radius:12px;padding:12px;font-size:12px;color:#607476}
        </style>
      </head>
      <body>
        <div class="card">
          <h1>SyncTheater for Android</h1>
          <p>Install the zero-lag synchronized speaker app over local Wi-Fi (\(mb)).</p>
          <a class="btn" href="/SyncTheater.apk">Download SyncTheater.apk</a>
          <div class="tip">When Android asks, tap <b>Allow from this source</b> to install, then open SyncTheater and tap your Mac under Nearby Hosts.</div>
        </div>
      </body>
      </html>
      """
      sendText(fd, status: "200 OK", contentType: "text/html; charset=utf-8", body: html)
      return
    }

    if path == "/SyncTheater.apk" || path == "/app.apk" || path == "/download" {
      guard let handle = try? FileHandle(forReadingFrom: apkFile),
            let attrs = try? FileManager.default.attributesOfItem(atPath: apkFile.path),
            let size = attrs[.size] as? Int64 else {
        sendText(fd, status: "500 Internal Server Error", contentType: "text/plain", body: "Cannot read APK.")
        return
      }
      defer { try? handle.close() }

      let header =
        "HTTP/1.1 200 OK\r\n" +
        "Content-Type: application/vnd.android.package-archive\r\n" +
        "Content-Disposition: attachment; filename=\"SyncTheater.apk\"\r\n" +
        "Content-Length: \(size)\r\n" +
        "Connection: close\r\n\r\n"
      guard writeAll(fd, data: Data(header.utf8)) else { return }

      while true {
        let chunk = (try? handle.read(upToCount: 65536)) ?? Data()
        if chunk.isEmpty { break }
        if !writeAll(fd, data: chunk) { break }
      }
      return
    }

    sendText(fd, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: "Not found")
  }

  private func sendText(_ fd: Int32, status: String, contentType: String, body: String) {
    let bodyData = Data(body.utf8)
    let header =
      "HTTP/1.1 \(status)\r\n" +
      "Content-Type: \(contentType)\r\n" +
      "Content-Length: \(bodyData.count)\r\n" +
      "Connection: close\r\n\r\n"
    _ = writeAll(fd, data: Data(header.utf8) + bodyData)
  }

  private func writeAll(_ fd: Int32, data: Data) -> Bool {
    data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return true }
      var offset = 0
      while offset < raw.count {
        let written = send(fd, base.advanced(by: offset), raw.count - offset, 0)
        if written <= 0 {
          if errno == EINTR { continue }
          return false
        }
        offset += written
      }
      return true
    }
  }
}
