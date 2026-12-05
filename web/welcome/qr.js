'use strict';

// Minimal QR code generator for the landing page (no third-party code).
// Byte mode, error correction level L, versions 1-5 (up to 106 bytes), which
// is plenty for the app's URL. Follows ISO/IEC 18004 and the structure of
// Project Nayuki's reference implementation. Renders to an SVG string.
(function (global) {
  // Level L, versions 1..5: data codewords and EC codewords (one block each).
  var DATA_CODEWORDS = [0, 19, 34, 55, 80, 108];
  var EC_CODEWORDS = [0, 7, 10, 15, 20, 26];
  var ALIGN_POS = [null, [], [6, 18], [6, 22], [6, 26], [6, 30]];

  // GF(256) with primitive polynomial 0x11D.
  function gfMul(x, y) {
    var z = 0;
    for (var i = 7; i >= 0; i--) {
      z = (z << 1) ^ ((z >>> 7) * 0x11d);
      z ^= ((y >>> i) & 1) * x;
    }
    return z & 0xff;
  }

  function rsDivisor(degree) {
    var result = [];
    for (var i = 0; i < degree - 1; i++) result.push(0);
    result.push(1);
    var root = 1;
    for (var k = 0; k < degree; k++) {
      for (var j = 0; j < result.length; j++) {
        result[j] = gfMul(result[j], root);
        if (j + 1 < result.length) result[j] ^= result[j + 1];
      }
      root = gfMul(root, 0x02);
    }
    return result;
  }

  function rsRemainder(data, divisor) {
    var result = divisor.map(function () { return 0; });
    data.forEach(function (b) {
      var factor = b ^ result.shift();
      result.push(0);
      divisor.forEach(function (coef, i) { result[i] ^= gfMul(coef, factor); });
    });
    return result;
  }

  function utf8Bytes(text) {
    var bytes = [];
    var s = unescape(encodeURIComponent(text));
    for (var i = 0; i < s.length; i++) bytes.push(s.charCodeAt(i));
    return bytes;
  }

  function encode(text) {
    var bytes = utf8Bytes(text);
    var version = 1;
    while (version <= 5 && bytes.length > DATA_CODEWORDS[version] - 2) version++;
    if (version > 5) throw new Error('Text too long for this QR generator');

    // Bit stream: mode (0100), 8-bit length, data, terminator, padding.
    var bits = [];
    function put(val, len) { for (var i = len - 1; i >= 0; i--) bits.push((val >>> i) & 1); }
    put(4, 4);
    put(bytes.length, 8);
    bytes.forEach(function (b) { put(b, 8); });
    var capacity = DATA_CODEWORDS[version] * 8;
    put(0, Math.min(4, capacity - bits.length));
    put(0, (8 - bits.length % 8) % 8);
    for (var pad = 0xec; bits.length < capacity; pad ^= 0xec ^ 0x11) put(pad, 8);

    var data = [];
    for (var i = 0; i < bits.length; i += 8) {
      var v = 0;
      for (var j = 0; j < 8; j++) v = (v << 1) | bits[i + j];
      data.push(v);
    }
    var codewords = data.concat(rsRemainder(data, rsDivisor(EC_CODEWORDS[version])));

    var size = version * 4 + 17;
    var modules = [], isFn = [];
    for (var y = 0; y < size; y++) {
      modules.push(new Array(size).fill(false));
      isFn.push(new Array(size).fill(false));
    }
    function setFn(x, y, dark) { modules[y][x] = dark; isFn[y][x] = true; }

    // Timing patterns.
    for (var t = 0; t < size; t++) { setFn(6, t, t % 2 === 0); setFn(t, 6, t % 2 === 0); }
    // Finder patterns with separators.
    [[3, 3], [size - 4, 3], [3, size - 4]].forEach(function (c) {
      for (var dy = -4; dy <= 4; dy++) {
        for (var dx = -4; dx <= 4; dx++) {
          var d = Math.max(Math.abs(dx), Math.abs(dy));
          var xx = c[0] + dx, yy = c[1] + dy;
          if (xx >= 0 && xx < size && yy >= 0 && yy < size) setFn(xx, yy, d !== 2 && d !== 4);
        }
      }
    });
    // Alignment patterns.
    var ap = ALIGN_POS[version], last = ap.length - 1;
    for (var ai = 0; ai < ap.length; ai++) {
      for (var aj = 0; aj < ap.length; aj++) {
        if ((ai === 0 && aj === 0) || (ai === 0 && aj === last) || (ai === last && aj === 0)) continue;
        for (var ady = -2; ady <= 2; ady++) {
          for (var adx = -2; adx <= 2; adx++) {
            setFn(ap[ai] + adx, ap[aj] + ady, Math.max(Math.abs(adx), Math.abs(ady)) !== 1);
          }
        }
      }
    }

    function drawFormat(mask) {
      var dataBits = (1 << 3) | mask; // level L = 01
      var rem = dataBits;
      for (var k = 0; k < 10; k++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
      var fb = ((dataBits << 10) | rem) ^ 0x5412;
      function bit(n) { return ((fb >>> n) & 1) !== 0; }
      for (var a = 0; a <= 5; a++) setFn(8, a, bit(a));
      setFn(8, 7, bit(6));
      setFn(8, 8, bit(7));
      setFn(7, 8, bit(8));
      for (var b = 9; b < 15; b++) setFn(14 - b, 8, bit(b));
      for (var c = 0; c < 8; c++) setFn(size - 1 - c, 8, bit(c));
      for (var e = 8; e < 15; e++) setFn(8, size - 15 + e, bit(e));
      setFn(8, size - 8, true);
    }
    drawFormat(0); // reserve the format areas

    // Place codewords in the zigzag order.
    var bitIndex = 0, total = codewords.length * 8;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right === 6) right = 5;
      for (var vert = 0; vert < size; vert++) {
        for (var col = 0; col < 2; col++) {
          var x = right - col;
          var upward = ((right + 1) & 2) === 0;
          var yy2 = upward ? size - 1 - vert : vert;
          if (!isFn[yy2][x] && bitIndex < total) {
            modules[yy2][x] = ((codewords[bitIndex >>> 3] >>> (7 - (bitIndex & 7))) & 1) !== 0;
            bitIndex++;
          }
        }
      }
    }

    function applyMask(mask) {
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          if (isFn[y][x]) continue;
          var inv;
          switch (mask) {
            case 0: inv = (x + y) % 2 === 0; break;
            case 1: inv = y % 2 === 0; break;
            case 2: inv = x % 3 === 0; break;
            case 3: inv = (x + y) % 3 === 0; break;
            case 4: inv = (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0; break;
            case 5: inv = (x * y) % 2 + (x * y) % 3 === 0; break;
            case 6: inv = ((x * y) % 2 + (x * y) % 3) % 2 === 0; break;
            default: inv = ((x + y) % 2 + (x * y) % 3) % 2 === 0;
          }
          if (inv) modules[y][x] = !modules[y][x];
        }
      }
    }

    // Simple penalty score (runs, 2x2 blocks, finder-like runs, balance).
    function penalty() {
      var score = 0, dark = 0;
      function lineScore(get) {
        var s = 0;
        for (var a = 0; a < size; a++) {
          var run = 1, line = '';
          for (var b = 0; b < size; b++) {
            var m = get(a, b);
            line += m ? '1' : '0';
            if (b > 0) {
              if (m === get(a, b - 1)) { run++; if (run === 5) s += 3; else if (run > 5) s++; }
              else run = 1;
            }
          }
          var re = /(?=(10111010000|00001011101))/g;
          while (re.exec(line)) { s += 40; re.lastIndex++; }
        }
        return s;
      }
      score += lineScore(function (r, c) { return modules[r][c]; });
      score += lineScore(function (c, r) { return modules[r][c]; });
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          if (modules[y][x]) dark++;
          if (y < size - 1 && x < size - 1) {
            var m = modules[y][x];
            if (m === modules[y][x + 1] && m === modules[y + 1][x] && m === modules[y + 1][x + 1]) score += 3;
          }
        }
      }
      var totalModules = size * size;
      score += Math.floor(Math.abs(dark * 20 - totalModules * 10) / totalModules) * 10;
      return score;
    }

    var best = 0, bestScore = Infinity;
    for (var mask = 0; mask < 8; mask++) {
      applyMask(mask);
      drawFormat(mask);
      var sc = penalty();
      if (sc < bestScore) { bestScore = sc; best = mask; }
      applyMask(mask); // undo (XOR)
    }
    applyMask(best);
    drawFormat(best);

    return { size: size, modules: modules, version: version, mask: best };
  }

  function toSvg(text, opts) {
    opts = opts || {};
    var qr = encode(text);
    var border = 4, dim = qr.size + border * 2, path = '';
    for (var y = 0; y < qr.size; y++) {
      for (var x = 0; x < qr.size; x++) {
        if (qr.modules[y][x]) path += 'M' + (x + border) + ',' + (y + border) + 'h1v1h-1z';
      }
    }
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + dim + ' ' + dim +
      '" shape-rendering="crispEdges" role="img" aria-label="' + (opts.label || 'QR code') + '">' +
      '<rect width="100%" height="100%" fill="' + (opts.light || '#ffffff') + '"/>' +
      '<path d="' + path + '" fill="' + (opts.dark || '#000000') + '"/></svg>';
  }

  global.BagsakQR = { encode: encode, toSvg: toSvg, _rs: { rsDivisor: rsDivisor, rsRemainder: rsRemainder } };
})(typeof window !== 'undefined' ? window : globalThis);
