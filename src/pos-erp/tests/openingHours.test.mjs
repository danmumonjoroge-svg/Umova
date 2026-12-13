// Run: node --test tests/openingHours.test.mjs   (from src/pos-erp)
import test from 'node:test';
import assert from 'node:assert/strict';
import { rowsFromHours, validateRows, summaryOf, hoursValue, hasWeek } from '../utils/openingHours.js';

const base = () => rowsFromHours({});
test('a profile with no timetable gives seven closed rows', () => { const r = base(); assert.equal(r.length, 7); assert.ok(r.every((x) => !x.open)); assert.equal(hasWeek({}), false); });
test('weekdays with the same hours are joined in the summary', () => {
  const r = base().map((x, i) => (i < 5 ? { ...x, open: true } : i === 5 ? { ...x, open: true, from: '09:00', to: '13:00' } : x));
  assert.equal(summaryOf(r), 'Mon–Fri 08:00–18:00, Sat 09:00–13:00, Sun closed');
});
test('the saved value carries the timetable the database reads, and round-trips', () => {
  const r = base().map((x, i) => (i < 6 ? { ...x, open: true } : x));
  const v = hoursValue(r, 'Closed on public holidays');
  assert.deepEqual(v.week.mon, [['08:00', '18:00']]); assert.deepEqual(v.week.sun, []);
  assert.match(v.text, /Mon–Sat 08:00–18:00, Sun closed\. Closed on public holidays/); assert.equal(v.note, 'Closed on public holidays');
  assert.deepEqual(rowsFromHours(v).map((x) => x.open), [true, true, true, true, true, true, false]);
});
test('nothing set and no note saves an empty value; a note alone is kept as text with no timetable', () => {
  assert.deepEqual(hoursValue(base(), ''), {});
  const v = hoursValue(base(), 'By appointment'); assert.equal(v.text, 'By appointment'); assert.equal(v.week, undefined);
});
test('mistakes are caught in plain words; overnight and all-day are allowed', () => {
  const r = base(); r[0] = { key: 'mon', open: true, from: '08:00', to: '08:00' };
  assert.match(validateRows(r), /Monday: the opening and closing times are the same/);
  r[0] = { key: 'mon', open: true, from: '', to: '18:00' }; assert.match(validateRows(r), /Monday: choose/);
  r[0] = { key: 'mon', open: true, from: '22:00', to: '02:00' }; assert.equal(validateRows(r), null);
  r[0] = { key: 'mon', open: true, from: '00:00', to: '24:00' }; assert.equal(validateRows(r), null);
});
test('the text never passes 200 characters (the profile limit)', () => {
  const r = base().map((x) => ({ ...x, open: true, from: '07:00', to: '19:30' })); assert.ok(JSON.stringify(hoursValue(r, 'x'.repeat(500))).length < 1200);
  assert.ok(hoursValue(r, 'x'.repeat(500)).text.length <= 190);
});
