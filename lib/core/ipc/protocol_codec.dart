import 'dart:convert';

const _invalidMessage = 'Invalid saqlume protocol message';
const protocolVersion = 1;

FormatException invalidProtocolMessage() =>
    const FormatException(_invalidMessage);

/// Raised when a decoded envelope carries a protocol version this build does
/// not speak. The envelope itself always parses, so both versions are known and
/// can be reported instead of dropping the connection without a reason.
class ProtocolVersionMismatch implements Exception {
  const ProtocolVersionMismatch({required this.expected, required this.actual});

  final int expected;
  final int actual;

  @override
  String toString() =>
      'saqlume protocol version mismatch: this build speaks version $expected, '
      'the helper speaks version $actual';

  @override
  bool operator ==(Object other) =>
      other is ProtocolVersionMismatch &&
      other.expected == expected &&
      other.actual == actual;

  @override
  int get hashCode => Object.hash(expected, actual);
}

class RequestEnvelope {
  const RequestEnvelope({
    required this.protocolVersion,
    required this.requestId,
    required this.type,
    required this.payload,
  });

  final int protocolVersion;
  final String requestId;
  final String type;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => {
    'protocol_version': protocolVersion,
    'request_id': requestId,
    'type': type,
    'payload': payload,
  };

  @override
  bool operator ==(Object other) =>
      other is RequestEnvelope &&
      other.protocolVersion == protocolVersion &&
      other.requestId == requestId &&
      other.type == type &&
      _jsonEquals(other.payload, payload);

  @override
  int get hashCode =>
      Object.hash(protocolVersion, requestId, type, _jsonHash(payload));
}

class ProtocolErrorPayload {
  const ProtocolErrorPayload({required this.code, required this.message});

  final String code;
  final String message;

  Map<String, Object?> toJson() => {'code': code, 'message': message};

  @override
  bool operator ==(Object other) =>
      other is ProtocolErrorPayload &&
      other.code == code &&
      other.message == message;

  @override
  int get hashCode => Object.hash(code, message);
}

class ResponseEnvelope {
  factory ResponseEnvelope({
    required int protocolVersion,
    required String requestId,
    required String type,
    Map<String, Object?>? payload,
    ProtocolErrorPayload? error,
  }) {
    if (requestId.isEmpty || (payload == null) == (error == null)) {
      throw invalidProtocolMessage();
    }
    return ResponseEnvelope._(
      protocolVersion: protocolVersion,
      requestId: requestId,
      type: type,
      payload: payload,
      error: error,
    );
  }

  const ResponseEnvelope._({
    required this.protocolVersion,
    required this.requestId,
    required this.type,
    this.payload,
    this.error,
  });

  final int protocolVersion;
  final String requestId;
  final String type;
  final Map<String, Object?>? payload;
  final ProtocolErrorPayload? error;

  Map<String, Object?> toJson() {
    if (requestId.isEmpty || (payload == null) == (error == null)) {
      throw invalidProtocolMessage();
    }
    return {
      'protocol_version': protocolVersion,
      'request_id': requestId,
      'type': type,
      if (payload != null) 'payload': payload,
      if (error != null) 'error': error!.toJson(),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is ResponseEnvelope &&
      other.protocolVersion == protocolVersion &&
      other.requestId == requestId &&
      other.type == type &&
      _jsonEquals(other.payload, payload) &&
      other.error == error;

  @override
  int get hashCode =>
      Object.hash(protocolVersion, requestId, type, _jsonHash(payload), error);
}

class ServerEventEnvelope {
  const ServerEventEnvelope({
    required this.protocolVersion,
    required this.type,
    required this.payload,
  });

  final int protocolVersion;
  String? get requestId => null;
  final String type;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => {
    'protocol_version': protocolVersion,
    'request_id': null,
    'type': type,
    'payload': payload,
  };
}

class ProtocolCodec {
  static RequestEnvelope decodeRequest(String line) {
    final message = _decodeMessage(line);
    final requestId = requiredString(message, 'request_id');
    final type = requiredString(message, 'type');
    if (requestId.isEmpty || type.isEmpty || !message.containsKey('payload')) {
      throw invalidProtocolMessage();
    }
    return RequestEnvelope(
      protocolVersion: _requiredProtocolVersion(message),
      requestId: requestId,
      type: type,
      payload: requiredObject(message, 'payload'),
    );
  }

  static ResponseEnvelope decodeResponse(String line) {
    final response = decodeResponseIgnoringVersion(line);
    _requireSupportedVersion(response.protocolVersion);
    return response;
  }

  /// Reads the stable envelope without applying the version gate, so a helper
  /// speaking another version can still deliver an answer — including the error
  /// that says the versions do not match.
  static ResponseEnvelope decodeResponseIgnoringVersion(String line) {
    final message = _decodeMessage(line);
    final type = requiredString(message, 'type');
    final requestId = requiredString(message, 'request_id');
    if (type.isEmpty || requestId.isEmpty) {
      throw invalidProtocolMessage();
    }
    final hasPayload = message.containsKey('payload');
    final hasError = message.containsKey('error');
    if (hasPayload == hasError) {
      throw invalidProtocolMessage();
    }
    return ResponseEnvelope(
      protocolVersion: _declaredProtocolVersion(message),
      requestId: requestId,
      type: type,
      payload: hasPayload ? requiredObject(message, 'payload') : null,
      error: hasError ? _decodeError(requiredObject(message, 'error')) : null,
    );
  }

  static ServerEventEnvelope decodeEvent(String line) {
    final message = _decodeMessage(line);
    final type = requiredString(message, 'type');
    if (type.isEmpty ||
        !message.containsKey('request_id') ||
        message['request_id'] != null ||
        !message.containsKey('payload')) {
      throw invalidProtocolMessage();
    }
    return ServerEventEnvelope(
      protocolVersion: _requiredProtocolVersion(message),
      type: type,
      payload: requiredObject(message, 'payload'),
    );
  }

  static String encodeRequest(RequestEnvelope request) {
    if (request.protocolVersion != protocolVersion ||
        request.requestId.isEmpty ||
        request.type.isEmpty) {
      throw invalidProtocolMessage();
    }
    return jsonEncode(request.toJson());
  }

  static Map<String, Object?> _decodeMessage(String line) {
    try {
      return objectMap(jsonDecode(line));
    } catch (_) {
      throw invalidProtocolMessage();
    }
  }

  static int _declaredProtocolVersion(Map<String, Object?> message) {
    final version = message['protocol_version'];
    if (version is! int) {
      throw invalidProtocolMessage();
    }
    return version;
  }

  static int _requiredProtocolVersion(Map<String, Object?> message) {
    final version = _declaredProtocolVersion(message);
    _requireSupportedVersion(version);
    return version;
  }

  static void _requireSupportedVersion(int version) {
    if (version != protocolVersion) {
      throw ProtocolVersionMismatch(
        expected: protocolVersion,
        actual: version,
      );
    }
  }

  static ProtocolErrorPayload _decodeError(Map<String, Object?> error) =>
      ProtocolErrorPayload(
        code: requiredString(error, 'code'),
        message: requiredString(error, 'message'),
      );
}

Map<String, Object?> objectMap(Object? value) {
  if (value is! Map) {
    throw invalidProtocolMessage();
  }
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw invalidProtocolMessage();
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

Map<String, Object?> requiredObject(Map<String, Object?> object, String key) {
  if (!object.containsKey(key)) {
    throw invalidProtocolMessage();
  }
  return objectMap(object[key]);
}

List<Map<String, Object?>> requiredObjectList(
  Map<String, Object?> object,
  String key,
) {
  final value = object[key];
  if (value is! List) {
    throw invalidProtocolMessage();
  }
  return value.map(objectMap).toList();
}

String requiredString(Map<String, Object?> object, String key) {
  final value = object[key];
  if (value is! String) {
    throw invalidProtocolMessage();
  }
  return value;
}

/// A string the helper may leave out, and refuses anything else in its place.
///
/// It lived twice as a private copy — once per model that needed it — and both
/// copies said the same thing.
String? optionalString(Map<String, Object?> object, String key) {
  final value = object[key];
  if (value == null) return null;
  if (value is! String) {
    throw invalidProtocolMessage();
  }
  return value;
}

int requiredInt(Map<String, Object?> object, String key) {
  final value = object[key];
  if (value is! int) {
    throw invalidProtocolMessage();
  }
  return value;
}

int requiredByteCount(Map<String, Object?> object, String key) {
  final value = requiredInt(object, key);
  if (!isByteCount(value)) {
    throw invalidProtocolMessage();
  }
  return value;
}

/// Whether a number can be a count of bytes at all.
///
/// The floor is the whole rule. There used to be a ceiling beside it, set to
/// the largest `int` there is — a comparison that cannot be false, and a bound
/// that could only be tested by overflowing past it into a negative number,
/// which is the floor's case wearing the ceiling's name. What comes off the
/// wire is bounded already: a number too large for an `int` decodes as a
/// double and is refused before it reaches here.
bool isByteCount(int value) => value >= 0;

double requiredDouble(Map<String, Object?> object, String key) {
  final value = object[key];
  if (value is! num) {
    throw invalidProtocolMessage();
  }
  return value.toDouble();
}

DateTime requiredDateTime(Map<String, Object?> object, String key) {
  final value = object[key];
  if (value is! String) {
    throw invalidProtocolMessage();
  }
  final date = DateTime.tryParse(value);
  if (date == null) {
    throw invalidProtocolMessage();
  }
  return date.toUtc();
}

/// The hash that [_jsonEquals] deserves: unordered over a map's entries,
/// ordered over a list's items.
///
/// `jsonEncode` was the hash, and it writes a map in insertion order — so two
/// payloads this equality calls the same came out with different hashes, and
/// either of them in a `Set`, or as a key in a `Map`, could not find the other.
int _jsonHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered([
      for (final entry in value.entries)
        Object.hash(entry.key, _jsonHash(entry.value)),
    ]);
  }
  if (value is List) {
    return Object.hashAll([for (final item in value) _jsonHash(item)]);
  }
  return value.hashCode;
}

bool _jsonEquals(Object? left, Object? right) {
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    return left.entries.every(
      (entry) =>
          right.containsKey(entry.key) &&
          _jsonEquals(entry.value, right[entry.key]),
    );
  }
  if (left is List && right is List) {
    return left.length == right.length &&
        List.generate(
          left.length,
          (index) => _jsonEquals(left[index], right[index]),
        ).every((equal) => equal);
  }
  return left == right;
}
