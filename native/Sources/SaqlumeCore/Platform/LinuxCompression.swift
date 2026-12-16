#if !canImport(Compression)
import CZlib

/// Apple's `Compression` calls the helper and its tests use, over zlib, where
/// that framework is missing. Apple's `COMPRESSION_ZLIB` is raw deflate (RFC
/// 1951, no zlib header), which zlib speaks with `windowBits` of -15. The
/// answers are Apple's: the bytes written, or 0 when the output did not fit
/// or the input was broken.
public struct compression_algorithm: Equatable, Sendable {
    let rawValue: Int32
}

public let COMPRESSION_ZLIB = compression_algorithm(rawValue: 0x205)

public func compression_decode_buffer(
    _ destination: UnsafeMutablePointer<UInt8>, _ destinationSize: Int,
    _ source: UnsafePointer<UInt8>, _ sourceSize: Int,
    _ scratch: UnsafeMutableRawPointer?, _ algorithm: compression_algorithm
) -> Int {
    guard algorithm == COMPRESSION_ZLIB, destinationSize > 0 else { return 0 }
    var stream = z_stream()
    guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return 0 }
    defer { inflateEnd(&stream) }
    stream.next_in = UnsafeMutablePointer(mutating: source)
    stream.avail_in = uInt(sourceSize)
    stream.next_out = destination
    stream.avail_out = uInt(destinationSize)
    let result = inflate(&stream, Z_FINISH)
    // Apple's call answers what it decoded even when the output is full
    // before the stream ends; only a broken stream gives nothing.
    guard result == Z_STREAM_END || result == Z_BUF_ERROR || result == Z_OK else { return 0 }
    return destinationSize - Int(stream.avail_out)
}

public func compression_encode_buffer(
    _ destination: UnsafeMutablePointer<UInt8>, _ destinationSize: Int,
    _ source: UnsafePointer<UInt8>, _ sourceSize: Int,
    _ scratch: UnsafeMutableRawPointer?, _ algorithm: compression_algorithm
) -> Int {
    guard algorithm == COMPRESSION_ZLIB, destinationSize > 0 else { return 0 }
    var stream = z_stream()
    guard deflateInit2_(
        &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY,
        ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)
    ) == Z_OK else { return 0 }
    defer { deflateEnd(&stream) }
    stream.next_in = UnsafeMutablePointer(mutating: source)
    stream.avail_in = uInt(sourceSize)
    stream.next_out = destination
    stream.avail_out = uInt(destinationSize)
    guard deflate(&stream, Z_FINISH) == Z_STREAM_END else { return 0 }
    return destinationSize - Int(stream.avail_out)
}
#endif
