const test = require('node:test');
const assert = require('node:assert/strict');
const {roi, normalize} = require('../web/scanner_bridge.js');

test('clamps valid ROI and resets invalid ROI', () => {
  assert.deepEqual(roi({left: -.2, top: .1, right: 1.2, bottom: .9}), {left: 0, top: .1, right: 1, bottom: .9});
  assert.deepEqual(roi({left: .8, top: .1, right: .2, bottom: .9}), {left: 0, top: 0, right: 1, bottom: 1});
});

test('maps cropped GS1 corners back to video pixels', () => {
  const value = normalize({text: '0101234567890128\u001d21SERIAL', format: 'DataMatrix', position: {topLeft:{x:1,y:2}, topRight:{x:3,y:2}, bottomRight:{x:3,y:4}, bottomLeft:{x:1,y:4}}}, 100, 80, {x:20,y:10});
  assert.equal(value.rawValue, '0101234567890128\u001d21SERIAL');
  assert.deepEqual(value.corners[0], {x:21,y:12});
});

test('normalizes UPC-A and rejects incomplete UPC-E', () => {
  assert.equal(normalize({text:'0123456789012',format:'UPCA',position:{topLeft:{x:0,y:0},topRight:{x:1,y:0},bottomRight:{x:1,y:1},bottomLeft:{x:0,y:1}}}, 2, 2, {x:0,y:0}).rawValue, '123456789012');
  assert.equal(normalize({text:'ignored',format:'UPCE',extra:'{}',position:{topLeft:{x:0,y:0},topRight:{x:1,y:0},bottomRight:{x:1,y:1},bottomLeft:{x:0,y:1}}}, 2, 2, {x:0,y:0}), null);
});

test('visible region of a cover-fitted video', () => {
  const {visibleRegion} = require('../web/scanner_bridge.js');
  // vídeo 1080x1920 (retrato) num ecrã 400x300: só a faixa central se vê
  const r = visibleRegion(1080, 1920, 400, 300);
  assert.equal(r.w, 1080);
  assert.equal(Math.round(r.h), 810);
  assert.equal(Math.round(r.y), 555);
});

test('native detector results keep corners in video pixels', () => {
  const {normalizeNative} = require('../web/scanner_bridge.js');
  const v = normalizeNative({rawValue: '5601234567890', format: 'ean_13', cornerPoints: [{x:1,y:2},{x:3,y:2},{x:3,y:4},{x:1,y:4}]}, 100, 80);
  assert.equal(v.format, 'EAN13');
  assert.deepEqual(v.corners[2], {x:3,y:4});
});

test('noisy corners become a stable upright rectangle', () => {
  const {rectFromQuad} = require('../web/scanner_bridge.js');
  // canto de baixo "desviado" (como no leitor nativo): continua retângulo
  const r = rectFromQuad([[0,0],[100,2],[104,30],[0,28]]);
  assert.ok(Math.abs(r.angle) < 0.05);
  assert.ok(Math.abs(r.w - 102) < 2);
  assert.ok(Math.abs(r.h - 28.5) < 2);
  // código de pernas para o ar não roda 180°
  const flipped = rectFromQuad([[100,30],[0,30],[0,0],[100,0]]);
  assert.ok(Math.abs(flipped.angle) < 0.01);
});

test('picks the main back camera on multi-camera phones', () => {
  const {pickMainBackCamera} = require('../web/scanner_bridge.js');
  const cams = [
    {deviceId: 'f', label: 'camera2 1, facing front'},
    {deviceId: 'uw', label: 'camera2 2, facing back'},
    {deviceId: 'main', label: 'camera2 0, facing back'},
    {deviceId: 'tele', label: 'camera2 3, facing back'},
  ];
  assert.equal(pickMainBackCamera(cams).deviceId, 'main');
  assert.equal(pickMainBackCamera([{deviceId: 'x', label: 'Back Camera'}]), null);
  assert.equal(pickMainBackCamera([
    {deviceId: 'w', label: 'Back Ultra Wide Camera'},
    {deviceId: 'b', label: 'Back Camera'},
  ]).deviceId, 'b');
});
