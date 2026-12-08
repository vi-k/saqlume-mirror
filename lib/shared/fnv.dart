import 'dart:convert';

/// FNV-1a, 64 bits, of the UTF-8 of [text], as sixteen hexadecimal digits.
///
/// An int here is 64 bits and multiplies modulo 2⁶⁴, which is the arithmetic
/// the hash is defined in. It is also signed, so the digits are written in two
/// halves of 32 bits rather than in one go.
String fnv1a64(String text) {
  var hash = 0xcbf29ce484222325;
  for (final byte in utf8.encode(text)) {
    hash ^= byte;
    hash *= 0x100000001b3;
  }
  String half(int bits) =>
      (bits & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return half(hash >> 32) + half(hash);
}
