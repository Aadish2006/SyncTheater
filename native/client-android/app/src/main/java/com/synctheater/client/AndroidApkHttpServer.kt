package com.synctheater.client

import android.content.Context
import java.io.BufferedInputStream
import java.io.BufferedReader
import java.io.File
import java.io.FileInputStream
import java.io.InputStreamReader
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Lightweight local HTTP server (port 9001) allowing an Android Host to share its own
 * installed APK directly over Wi-Fi / Hotspot to nearby friends' Android phones.
 */
class AndroidApkHttpServer(context: Context, private val port: Int = 9001) {
  private val apkFile = File(context.applicationInfo.sourceDir)
  private val running = AtomicBoolean(false)
  private var serverSocket: ServerSocket? = null
  private val executor = Executors.newCachedThreadPool()

  var boundPort: Int = 0
    private set

  fun start(): Boolean {
    if (running.get()) return true
    if (!apkFile.exists() || !apkFile.canRead()) return false
    return runCatching {
      val srv = ServerSocket(port)
      serverSocket = srv
      boundPort = srv.localPort
      running.set(true)
      executor.execute {
        while (running.get()) {
          val client = runCatching { srv.accept() }.getOrNull() ?: break
          executor.execute { handleClient(client) }
        }
      }
      true
    }.getOrDefault(false)
  }

  fun stop() {
    running.set(false)
    runCatching { serverSocket?.close() }
    serverSocket = null
    boundPort = 0
  }

  private fun handleClient(socket: Socket) {
    socket.use { sock ->
      runCatching {
        sock.soTimeout = 5000
        val reader = BufferedReader(InputStreamReader(sock.getInputStream()))
        val requestLine = reader.readLine().orEmpty()
        val parts = requestLine.split(' ')
        val rawPath = if (parts.size >= 2) parts[1] else "/"
        val path = rawPath.substringBefore('?')

        val out = sock.getOutputStream()
        if (path == "/" || path == "/index.html") {
          val sizeMb = String.format("%.1f MB", apkFile.length().toDouble() / (1024.0 * 1024.0))
          val html = """
            <!doctype html>
            <html>
            <head>
              <meta name="viewport" content="width=device-width,initial-scale=1">
              <title>Get SyncTheater Android</title>
              <style>
                body{margin:0;font-family:-apple-system,sans-serif;background:#283C3E;color:#fff;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:20px}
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
                <p>Shared directly from the room Host over Wi-Fi ($sizeMb).</p>
                <a class="btn" href="/SyncTheater.apk">Download SyncTheater.apk</a>
                <div class="tip">When Android prompts, tap <b>Allow from this source</b> to install, then open SyncTheater and tap Nearby Hosts.</div>
              </div>
            </body>
            </html>
          """.trimIndent().toByteArray(Charsets.UTF_8)
          val header =
            "HTTP/1.1 200 OK\r\n" +
            "Content-Type: text/html; charset=utf-8\r\n" +
            "Content-Length: ${html.size}\r\n" +
            "Connection: close\r\n\r\n"
          out.write(header.toByteArray(Charsets.UTF_8))
          out.write(html)
          out.flush()
          return
        }

        if (path == "/SyncTheater.apk" || path == "/app.apk" || path == "/download") {
          val len = apkFile.length()
          val header =
            "HTTP/1.1 200 OK\r\n" +
            "Content-Type: application/vnd.android.package-archive\r\n" +
            "Content-Disposition: attachment; filename=\"SyncTheater.apk\"\r\n" +
            "Content-Length: $len\r\n" +
            "Connection: close\r\n\r\n"
          out.write(header.toByteArray(Charsets.UTF_8))
          val buf = ByteArray(65536)
          BufferedInputStream(FileInputStream(apkFile)).use { fis ->
            while (running.get()) {
              val read = fis.read(buf)
              if (read <= 0) break
              out.write(buf, 0, read)
            }
          }
          out.flush()
          return
        }

        val nf = "Not found".toByteArray(Charsets.UTF_8)
        out.write(
          ("HTTP/1.1 404 Not Found\r\nContent-Length: ${nf.size}\r\nConnection: close\r\n\r\n")
            .toByteArray(Charsets.UTF_8)
        )
        out.write(nf)
        out.flush()
      }
    }
  }
}
