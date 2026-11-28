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
