import CryptoKit
import Foundation

/// CryptoKit has no C or Objective-C API, so it needs a Swift shim with a C entry point.
/// Writes the 32-byte digest to `out`; returns false if `out` is too small.
@_cdecl("bloodswift_sha256")
public func bloodswiftSHA256(
    _ data: UnsafePointer<UInt8>?, _ count: Int,
    _ out: UnsafeMutablePointer<UInt8>?, _ outCount: Int
) -> Int32 {
    guard let out, outCount >= 32 else { return 0 }
    let digest = SHA256.hash(data: UnsafeBufferPointer(start: data, count: count))
    for (i, byte) in digest.enumerated() { out[i] = byte }
    return 1
}
