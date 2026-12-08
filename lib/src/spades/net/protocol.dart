/// The Spades table protocol's wire format: versioned JSON messages.
///
/// Every frame is one JSON object `{v, t, ...}`. [v] is
/// [spadesProtocolVersion]; a frame with any other version, an unknown type
/// or bad JSON is dropped by [SpadesMsg.tryDecode].
///
/// Guest -> host (intents only; the host decides what happens):
///   join  {table, name, code?, seat?}   ask for a seat
///   seat  {seat}                         move to an open seat (lobby only)
///   bid   {n, id?}                       bid n tricks (0 = nil)
///   play  {card, id?}                    play a card ("AS", "TH", ...)
///   leave {}                             leave the table
///   chat  {text, id?}                    say something at the table
///   react {emoji, id?}                   an emoji reaction at the table
///   watch {table?, name, code?}          watch from a Plaza screen (no seat)
/// Host -> guest:
///   welcome {seat, lobby}                you are in, at this seat
///   reject  {reason}                     not admitted (then the link closes)
///   lobby   {lobby}                      seats changed
///   state   {state}                      the table as this seat may see it
///   nack    {reason, id?}                your intent was refused
///   end     {reason, over, record?, rules?}  the table is closed; record (seed
///                                        + full move log) and rules only after
///                                        game over, never during play
///   talk     {line}                      one chat line or reaction, relayed
///                                        to every seat AND every spectator
///   watching {lobby, history, feat}      you are watching (no seat)
///   view     {state}                     the table as a spectator may see
///                                        it: public facts only, no hand
///
/// Talk + watch (Dec 2026) are additive frame types inside the same v1
/// envelope: a host or guest from before them drops the unknown types (see
/// [tryDecode]) and plays on unchanged. A host that has them says so with
/// `feat` ([spadesFeatures]) in `welcome` and `watching`.
///
/// v1 frames are NOT encrypted (see lan_transport.dart).
library spades_net_protocol;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'identity.dart';

/// Table protocol version. Also carried in every [TableListing] and the
/// pairing payload, so an older app can tell it can't join.
const int spadesProtocolVersion = 1;

/// Optional frame families this build speaks (sent in `welcome` and
/// `watching`): `talk1` = chat + react + talk, `watch1` = watch + watching
/// + view.
const List<String> spadesFeatures = ['talk1', 'watch1'];

/// What every guest sees when the host goes away mid-table (it closed the
/// table, left, or its phone dropped off the network). There is no host
/// migration in v1: the table ends for everyone.
const String spadesHostLeftText = 'Host left the table.';

class SpadesMsg {
  const SpadesMsg(this.type, [this.data = const {}]);

  static const join = 'join';
  static const seat = 'seat';
  static const bid = 'bid';
  static const play = 'play';
  static const leave = 'leave';
  static const welcome = 'welcome';
  static const reject = 'reject';
  static const lobby = 'lobby';
  static const state = 'state';
  static const nack = 'nack';
  static const end = 'end';
  static const chat = 'chat';
  static const react = 'react';
  static const watch = 'watch';
  static const talk = 'talk';
  static const watching = 'watching';
  static const view = 'view';

  static const Set<String> types = {
    join,
    seat,
    bid,
    play,
    leave,
    welcome,
    reject,
    lobby,
    state,
    nack,
    end,
    chat,
    react,
    watch,
    talk,
    watching,
    view,
  };

  final String type;
  final Map<String, dynamic> data;

  String encode() =>
      jsonEncode({'v': spadesProtocolVersion, 't': type, ...data});

  static SpadesMsg? tryDecode(String raw) {
    try {
      final m = jsonDecode(raw);
      if (m is! Map<String, dynamic>) return null;
      final t = m['t'];
      if (m['v'] != spadesProtocolVersion ||
          t is! String ||
          !types.contains(t)) {
        return null;
      }
      return SpadesMsg(
        t,
        Map<String, dynamic>.from(m)
          ..remove('v')
          ..remove('t'),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() => 'SpadesMsg($type $data)';
}

/// The 6-digit join code for a table id (32 hex): first 3 bytes of
/// sha256(tableId) mod 1,000,000. Same scheme as Plaza-Brawler's session
/// code, so the host checks a typed code without any lookup.
///
/// SECURITY: this is a public-by-design convenience code, NOT a secret and
/// NOT access control. Anyone who sees or guesses the table id (it is in
/// the QR and in LAN table listings) can compute the code.
String spadesTableCode(String tableId) {
  final d = sha256.convert(spadesUnhex(tableId)).bytes;
  return (((d[0] << 16) | (d[1] << 8) | d[2]) % 1000000).toString().padLeft(
    6,
    '0',
  );
}
