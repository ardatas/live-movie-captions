import { test } from 'node:test';
import assert from 'node:assert/strict';
import { currentCaption, demoCues } from './captions.mjs';
const result = (transcript, isFinal) => Object.assign([{ transcript }], { isFinal });
test('updates the visible text without repeating already committed results', () => {
  assert.equal(currentCaption({resultIndex: 1, results: [result('eski', true), result('Merhaba', true), result(' dünya ', false)]}), 'Merhaba dünya');
});
test('handles empty and whitespace-only updates', () => {
  assert.equal(currentCaption({resultIndex: 0, results: [result(' ', false)]}), '');
  assert.equal(currentCaption({resultIndex: 0, results: []}), '');
});
test('provides multiple demo cues without microphone input', () => {
  assert.equal(demoCues.length, 3);
  assert.ok(demoCues.every(x => x.trim()));
});
