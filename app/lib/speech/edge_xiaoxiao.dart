// Microsoft Edge Read Aloud transport for the Xiaoxiao voice.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'edge_speech_handshake.dart';

const _token = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';
const _version = '143.0.3650.75';
const _maxAudio = 16 * 1024 * 1024;
const _config =
    '{"context":{"synthesis":{"audio":{"metadataoptions":'
    '{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},'
    '"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}';
final _random = Random.secure();
final _xml = HtmlEscape(HtmlEscapeMode.element);
final _invalidXml = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]');

String _requestId() => List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

String _timestamp(DateTime now) {
  final [weekday, day, month, year, time, _] = HttpDate.format(now).split(' ');
  return '${weekday.substring(0, 3)} $month $day $year $time GMT+0000 (Coordinated Universal Time)';
}

bool _path(String headers, String path) => headers.split('\r\n').any((line) => line.toLowerCase() == 'path:$path');

/// Sends only the text of the utterance to Microsoft and returns MP3 frames.
Future<Uint8List> synthesizeEdgeXiaoxiao(String text, Duration timeout) async {
  final client = HttpClient()..connectionTimeout = timeout;
  final audio = BytesBuilder(copy: false);
  final pending = StringBuffer();
  var count = 0;
  final cleaned = text.replaceAll(_invalidXml, ' ').trim();
  if (cleaned.isEmpty) throw const FormatException('Edge TTS received empty text');

  Future<Uint8List> synthesize() async {
    for (final rune in cleaned.runes) {
      pending.writeCharCode(rune);
      if (++count == 500) {
        await _synthesizePiece(client, pending.toString(), audio, timeout);
        pending.clear();
        count = 0;
      }
    }
    if (pending.isNotEmpty) await _synthesizePiece(client, pending.toString(), audio, timeout);
    return audio.takeBytes();
  }

  try {
    return await synthesize().timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

Future<void> _synthesizePiece(HttpClient client, String text, BytesBuilder audio, Duration timeout) async {
  if (text.trim().isEmpty) return;
  final now = DateTime.now().toUtc();
  final timestamp = _timestamp(now);
  final socket = await _connect(client, now);
  final deadline = Timer(timeout, () => unawaited(socket.close()));
  try {
    final ssml =
        "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='zh-CN'>"
        "<voice name='Microsoft Server Speech Text to Speech Voice (zh-CN, XiaoxiaoNeural)'>"
        "<prosody rate='+0%' pitch='+0Hz' volume='+0%'>${_xml.convert(text)}</prosody></voice></speak>";
    socket.add(
      'X-Timestamp:$timestamp\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n$_config\r\n',
    );
    socket.add(
      'X-RequestId:${_requestId()}\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:${timestamp}Z\r\nPath:ssml\r\n\r\n$ssml',
    );
    final start = audio.length;
    await for (final message in socket.timeout(timeout)) {
      if (message is String && _path(message.split('\r\n\r\n').first, 'turn.end')) {
        if (audio.length == start) throw const FormatException('Edge TTS returned no audio');
        return;
      }
      if (message is! List<int> || message.length < 2) continue;
      final payload = 2 + (message[0] << 8) + message[1];
      if (payload >= message.length) continue;
      if (!_path(ascii.decode(message.sublist(2, payload), allowInvalid: true), 'audio')) continue;
      if (audio.length + message.length - payload > _maxAudio) {
        throw const FormatException('Edge TTS audio exceeded the size limit');
      }
      audio.add(message is Uint8List ? Uint8List.sublistView(message, payload) : message.sublist(payload));
    }
    throw const FormatException('Edge TTS closed before completing');
  } finally {
    deadline.cancel();
    unawaited(socket.close());
  }
}

/// Use the HTTP upgrade explicitly to keep Edge's handshake headers intact.
Future<WebSocket> _connect(HttpClient client, DateTime now) async {
  final url = Uri.https('speech.platform.bing.com', '/consumer/speech/synthesize/readaloud/edge/v1', {
    'TrustedClientToken': _token,
    'ConnectionId': _requestId(),
    'Sec-MS-GEC': edgeSpeechVerification(_token, now.millisecondsSinceEpoch ~/ 1000),
    'Sec-MS-GEC-Version': '2-$_version',
  });
  final key = base64.encode(List.generate(16, (_) => _random.nextInt(256)));
  final request = await client.getUrl(url);
  request.followRedirects = false;
  final headers = {
    'Origin': 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold',
    'Cookie': 'muid=${_requestId().toUpperCase()};',
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0',
    'Upgrade': 'websocket',
    'Connection': 'Upgrade',
    'Sec-WebSocket-Version': '13',
    'Sec-WebSocket-Key': key,
    'Pragma': 'no-cache',
    'Cache-Control': 'no-cache',
    'Accept-Language': 'en-US,en;q=0.9',
  };
  headers.forEach(request.headers.set);
  final response = await request.close();
  if (response.statusCode != HttpStatus.switchingProtocols) {
    throw FormatException('Edge TTS HTTP ${response.statusCode}');
  }
  final accept = base64.encode(sha1.convert(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')).bytes);
  if (response.headers.value('sec-websocket-accept') != accept ||
      response.headers.value(HttpHeaders.upgradeHeader)?.toLowerCase() != 'websocket') {
    throw const FormatException('Invalid Edge TTS WebSocket handshake');
  }
  return WebSocket.fromUpgradedSocket(
    await response.detachSocket(),
    serverSide: false,
    compression: CompressionOptions.compressionOff,
  );
}
