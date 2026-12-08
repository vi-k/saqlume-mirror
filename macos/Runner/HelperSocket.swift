import Darwin
import Foundation

/// Whether the helper is answering on its Unix socket.
///
/// The socket is the only source of truth for whether the helper is running, and
/// the file is not the socket. A helper that is killed rather than stopped leaves
/// the file behind; taking that for a running helper would refuse to remove the
/// data folder for good. Only a connection settles it.
enum HelperSocket {
  static func isAnswering(at url: URL) -> Bool {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }

    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    let path = url.path
    guard path.utf8.count < capacity else { return false }
    withUnsafeMutablePointer(to: &address.sun_path) { field in
      field.withMemoryRebound(to: CChar.self, capacity: capacity) {
        _ = strlcpy($0, path, capacity)
      }
    }

    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    return withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(descriptor, $0, length) == 0
      }
    }
  }
}
