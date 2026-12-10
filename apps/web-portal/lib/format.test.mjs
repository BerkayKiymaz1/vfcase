import { test } from 'node:test';
import assert from 'node:assert/strict';
import { formatAmount, statusLabel } from './format.mjs';

test('formats amounts as Turkish lira', () => {
  assert.match(formatAmount('1299.00'), /1\.299,00/);
});

test('translates known statuses', () => {
  assert.equal(statusLabel('SHIPPED'), 'Kargoda');
});

test('passes unknown statuses through', () => {
  assert.equal(statusLabel('LOST'), 'LOST');
});
