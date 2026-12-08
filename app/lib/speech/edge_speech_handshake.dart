// SPDX-License-Identifier: LGPL-3.0-only
// Port of Operit's EdgeSpeechHandshake.kt, based on rany2/edge-tts.
// See THIRD_PARTY_NOTICES.md.

import 'dart:convert';
import 'dart:typed_data';

const _initial = <int>[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];

const _firstBlockState = <int>[
  0xfd9fbea2,
  0x91243ce7,
  0xbe499094,
  0xcd2e1e0a,
  0x6c006f49,
  0x04bd35ab,
  0xfeb0a7e4,
  0x03effbd2,
];

const _firstBlockSchedule = <int>[
  0xeb24bf9e,
  0x1558691f,
  0xa0c09ee2,
  0x0cfa32ba,
  0xa622ee8c,
  0xd1dd9491,
  0xc0dd25a0,
  0xf9e70ab6,
  0xf0c31573,
  0x7058ce4e,
  0x7188e606,
  0x00e5ab33,
  0xd258b060,
  0x72766564,
];

const _roundConstants = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

const _coefficients = <int>[
  0xe82e91b1,
  0x44de24c6,
  0x3beb65bc,
  0xc89c5933,
  0x8d1ec211,
  0x314ef5d5,
  0xe92491b1,
  0xf0a5b9d5,
  0x06064cf3,
  0xda79fa60,
  0xbed20560,
  0x89f9c9f8,
  0x35fa38c6,
  0xcb49e3c6,
];

const _offsets = <int>[
  0xb32700d0,
  0x88dff51d,
  0x29514038,
  0xb328cbdf,
  0xd405b4d5,
  0x26e55f3c,
  0x607801c6,
  0x82b2c1fb,
  0xfa51a3da,
  0x207cc464,
  0x3c3c74f3,
  0xd2d14b61,
  0xbb04a2c1,
  0xc5626167,
];

const _wordMask = 0xffffffff;
int _word(int value) => value & _wordMask;
int _rotate(int value, int bits) => (_word(value) >>> bits) | _word(value << (32 - bits));
int _sigma0(int value) => _rotate(value, 7) ^ _rotate(value, 18) ^ (value >>> 3);
int _sigma1(int value) => _rotate(value, 17) ^ _rotate(value, 19) ^ (value >>> 10);

String edgeSpeechVerification(String token, int unixSeconds) {
  final seconds = unixSeconds + 11644473600;
  final ticks = (seconds - seconds % 300) * 10000000;
  final input = ascii.encode('$ticks$token');
  final digest = _digest(input);
  return '${_hex(_checksum(input, digest))}-${_hex(digest)}';
}

String _hex(Uint8List bytes) => bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

Uint32List _rounds(List<int> state, Uint32List words, int start) {
  final work = Uint32List.fromList(state);
  for (var i = start; i < 64; i++) {
    final [a, b, c, _, e, f, g, h] = work;
    final constant = start == 14 && i == 14 ? 0xc9dc06a7 : _roundConstants[i];
    final sum1 = _rotate(e, 6) ^ _rotate(e, 11) ^ _rotate(e, 25);
    final sum0 = _rotate(a, 2) ^ _rotate(a, 13) ^ _rotate(a, 22);
    final t1 = h + sum1 + (g ^ (e & (f ^ g))) + constant + words[i];
    final t2 = sum0 + ((a & b) | (c & (a | b)));
    for (var j = 7; j > 0; j--) {
      work[j] = work[j - 1];
    }
    work[4] += t1;
    work[0] = t1 + t2;
  }
  return work;
}

void _expand(Uint32List words, int start) {
  for (var i = start; i < 64; i++) {
    words[i] = _sigma1(words[i - 2]) + words[i - 7] + _sigma0(words[i - 15]) + words[i - 16];
  }
}

Uint8List _digest(List<int> input) {
  final words = Uint32List(64);
  final prefix = ByteData.sublistView(Uint8List.fromList([0, ...input.take(7)]));
  words[14] = prefix.getUint32(0);
  words[15] = prefix.getUint32(4);
  for (var i = 16; i < 30; i++) {
    final upper = _sigma1(words[i - 2]);
    final lower = _sigma0(words[i - 15]);
    words[i] =
        _firstBlockSchedule[i - 16] +
        (i == 16 ? upper ^ 0x000b92c0 : upper) +
        words[i - 7] +
        (i == 29 ? lower ^ 0x059c0b80 : lower);
  }
  words[30] = _sigma1(words[28]) + words[23] + _sigma0(words[15]) + words[14] + 0xc9dc06a7 - _roundConstants[14];
  _expand(words, 31);
  var state = _rounds(_firstBlockState, words, 14);
  for (var i = 0; i < state.length; i++) {
    state[i] += _initial[i];
  }

  final totalLength = 57 + input.length;
  final padding = (55 - totalLength) % 64;
  final tail = Uint8List(input.length - 7 + 1 + padding + 8);
  tail.setRange(0, input.length - 7, input, 7);
  tail[input.length - 7] = 0x80;
  final data = ByteData.sublistView(tail)..setUint64(tail.length - 8, totalLength * 8);
  for (var offset = 0; offset < tail.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      words[i] = data.getUint32(offset + i * 4);
    }
    _expand(words, 16);
    final next = _rounds(state, words, 0);
    for (var i = 0; i < state.length; i++) {
      next[i] += state[i];
    }
    state = next;
  }
  final result = ByteData(32);
  for (var i = 0; i < state.length; i++) {
    result.setUint32(i * 4, state[i]);
  }
  return result.buffer.asUint8List();
}

Uint8List _checksum(List<int> input, Uint8List digest) {
  final keys = ByteData.sublistView(digest);
  final keyA = keys.getUint32(0, Endian.little) | 1;
  final keyB = keys.getUint32(4, Endian.little) | 1;
  final factors = [keyA * 0x82893933, keyB * 0x82893933];
  final padded = Uint8List((input.length + 8) ~/ 8 * 8)..setRange(1, input.length + 1, input);
  final data = ByteData.sublistView(padded);
  final terms = Uint32List(_coefficients.length + padded.length ~/ 4);
  final additions = Uint32List(terms.length)..setAll(0, _offsets);
  for (var i = 0; i < _coefficients.length; i++) {
    terms[i] = _coefficients[i] * factors[i % 2];
  }
  for (var i = _coefficients.length; i < terms.length; i++) {
    final word = data.getUint32((i - _coefficients.length) * 4, Endian.little);
    terms[i] = word * (i.isEven ? keyA : keyB);
    additions[i] = _rotate(word, 16) * (i.isEven ? 0xef0569fb : 0xc31713db);
  }
  terms[_coefficients.length] += 0xf2f90b1a * factors[0];
  additions[_coefficients.length] += 0x0b1a0000;
  var swap = 0;
  var last = 0;
  var state = 0;
  var sum = 0;
  for (var i = 0; i < terms.length; i += 2) {
    final x = terms[i];
    final y = terms[i + 1];
    final left = _rotate(additions[i] + x, 16) * 0x76f50f34;
    final right = _rotate(additions[i + 1] + y, 16) * 0x1881ce3c;
    last = _word(_rotate(right, 16) * 0x35bd1ec9 + right);
    swap = _word(swap + _rotate(left, 16) * 0xc3efea97 + left + last);
    state = _rotate(state * keyA + x, 16) * 0xcf98b111;
    state = _rotate(state, 16) * 0x87085b9f;
    state = _rotate(state, 16) * 0x12ceb96d;
    state = _word(_rotate(state, 16) * 0x257e1d83);
    sum = _word(sum + state);
    state = _rotate(state * keyB + y, 16) * 0xa27416f5;
    state = _rotate(state, 16) * 0xd38396ff;
    state = _rotate(state, 16) * 0x7c932b89;
    state = _word(_rotate(state, 16) * 0xbfa49f69);
    sum = _word(sum + state);
  }
  return (ByteData(8)
        ..setUint32(0, last ^ state, Endian.little)
        ..setUint32(4, swap ^ sum, Endian.little))
      .buffer
      .asUint8List();
}
