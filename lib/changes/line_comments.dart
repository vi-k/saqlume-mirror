import 'package:flutter/foundation.dart';

import 'line_place.dart';

/// What a session said to a comment: whether it did what was asked, its
/// words, and which session, when.
typedef LineAnswer = ({bool fixed, String by, DateTime at});

/// What was said under a comment on a task's changes (task 382): the owner's
/// words of packet [packet], or with [answer] a session's to all of them up
/// to that packet.
@immutable
final class LineSaid {
  const LineSaid({required this.packet, this.text = '', this.answer});

  static LineSaid? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final packet = json['packet'];
    if (packet is! int) return null;
    return LineSaid(
      packet: packet,
      text: switch (json['text']) {
        final String text => text,
        _ => '',
      },
      answer: switch (json) {
        {
          'by': final String by,
          'at': final int at,
          'fixed': final bool fixed,
        } =>
          (
            fixed: fixed,
            by: by,
            at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
          ),
        _ => null,
      },
    );
  }

  final int packet;
  final String text;
  final LineAnswer? answer;
}

/// A comment the owner sent: where it was put and what was said under it.
@immutable
final class LineComment {
  const LineComment({
    required this.number,
    required this.id,
    required this.place,
    required this.thread,
    this.closed = false,
  });

  static LineComment? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final number = json['number'], id = json['id'];
    final place = LinePlace.tryFromJson(json['place']);
    if (number is! int || id is! String || place == null) return null;
    return LineComment(
      number: number,
      id: id,
      place: place,
      thread: List.unmodifiable([
        if (json['thread'] case final List<Object?> thread)
          for (final said in thread) ?LineSaid.tryFromJson(said),
      ]),
      closed: json['closed'] == true,
    );
  }

  final int number;

  /// The window's own, given before it was sent.
  final String id;
  final LinePlace place;
  final List<LineSaid> thread;
  final bool closed;

  /// The last packet with the owner's words on it.
  int get _asked =>
      thread.where((said) => said.answer == null).lastOrNull?.packet ?? 0;

  /// Whether a session that had read all the owner said has answered.
  bool get answered {
    final asked = _asked;
    return thread.any((said) => said.answer != null && said.packet >= asked);
  }

  /// Whether it waits for a session's answer.
  bool get due => !closed && !answered;
}

/// The comments sent together: the owner's words to all of them.
@immutable
final class LinePacket {
  const LinePacket({
    required this.number,
    required this.id,
    required this.at,
    this.words = '',
    this.stage,
    this.returned = false,
    this.delivered = false,
    this.noted = false,
  });

  static LinePacket? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final number = json['number'], id = json['id'], at = json['at'];
    if (number is! int || id is! String || at is! int) return null;
    return LinePacket(
      number: number,
      id: id,
      at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
      words: switch (json['words']) {
        final String words => words,
        _ => '',
      },
      stage: switch (json['stage']) {
        final String stage => stage,
        _ => null,
      },
      returned: json['returned'] == true,
      delivered: json['delivered'] is int,
      noted: json['notice'] is String,
    );
  }

  final int number;
  final String id;
  final DateTime at;
  final String words;

  /// The stage the task was at, and whether it was returned with them.
  final String? stage;
  final bool returned;

  /// Of comments on a session's changes: whether the session has the packet,
  /// typed into its console or read as a note, and whether the note is left
  /// for it (task 453). A task's packets say neither: its feed has them.
  final bool delivered, noted;
}

/// The owner's comments on what a task changed, as its folder keeps them
/// (`line-comments.json`).
@immutable
final class LineComments {
  const LineComments({this.packets = const [], this.comments = const []});

  static LineComments? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    return LineComments(
      packets: List.unmodifiable([
        if (json['packets'] case final List<Object?> packets)
          for (final packet in packets) ?LinePacket.tryFromJson(packet),
      ]),
      comments: List.unmodifiable([
        if (json['comments'] case final List<Object?> comments)
          for (final comment in comments) ?LineComment.tryFromJson(comment),
      ]),
    );
  }

  static const none = LineComments();

  final List<LinePacket> packets;
  final List<LineComment> comments;

  LinePacket? packet(int number) =>
      packets.where((packet) => packet.number == number).firstOrNull;

  LineComment? comment(int number) =>
      comments.where((comment) => comment.number == number).firstOrNull;
}
