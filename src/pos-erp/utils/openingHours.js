// Weekly opening hours kept in the business profile as { text, note, week: { mon: [["08:00","18:00"]], ..., sun: [] } }.
// Times are Kenya time. This file is the ONE place that builds and checks the timetable; the database reads the same shape (SQL _mkt_open_now).
export const DAYS = [['mon', 'Monday'], ['tue', 'Tuesday'], ['wed', 'Wednesday'], ['thu', 'Thursday'], ['fri', 'Friday'], ['sat', 'Saturday'], ['sun', 'Sunday']];
const SHORT = { mon: 'Mon', tue: 'Tue', wed: 'Wed', thu: 'Thu', fri: 'Fri', sat: 'Sat', sun: 'Sun' };
const HM = /^([01]?[0-9]|2[0-3]):[0-5][0-9]$/;
export const pad = (x) => (/^\d:/.test(x) ? '0' + x : x);

// a form row set from a saved profile value: [{ key, open, from, to }]
export function rowsFromHours(h) {
  const week = h && typeof h === 'object' && h.week && typeof h.week === 'object' ? h.week : null;
  return DAYS.map(([key]) => {
    const r = week && Array.isArray(week[key]) && Array.isArray(week[key][0]) ? week[key][0] : null;
    return { key, open: !!r, from: r ? pad(String(r[0])) : '08:00', to: r ? pad(String(r[1])) : '18:00' };
  });
}
export const hasWeek = (h) => !!(h && typeof h === 'object' && h.week && typeof h.week === 'object');

export function validateRows(rows) {
  for (const r of rows) {
    if (!r.open) continue;
    const name = DAYS.find(([k]) => k === r.key)[1];
    if (!HM.test(r.from) || !(HM.test(r.to) || r.to === '24:00')) return `${name}: choose the opening and closing time.`;
    if (r.from === r.to) return `${name}: the opening and closing times are the same. For all day use 00:00 to 24:00.`;
  }
  return null;
}

// "Mon–Fri 08:00–18:00, Sat 09:00–13:00, Sun closed"
export function summaryOf(rows) {
  const parts = []; let i = 0;
  const sig = (r) => (r.open ? `${r.from}–${r.to}` : 'closed');
  while (i < rows.length) {
    let j = i; while (j + 1 < rows.length && sig(rows[j + 1]) === sig(rows[i])) j += 1;
    parts.push(`${j > i ? SHORT[rows[i].key] + '–' + SHORT[rows[j].key] : SHORT[rows[i].key]} ${sig(rows[i])}`); i = j + 1;
  }
  return parts.join(', ');
}

// the value saved in the profile
export function hoursValue(rows, note) {
  const n = (note || '').trim();
  if (!rows.some((r) => r.open) && !n) return {};
  const week = {}; rows.forEach((r) => { week[r.key] = r.open ? [[pad(r.from), r.to]] : []; });
  const anyOpen = rows.some((r) => r.open);
  return { text: ((anyOpen ? summaryOf(rows) : '') + (n ? (anyOpen ? '. ' : '') + n : '')).slice(0, 190), ...(n ? { note: n.slice(0, 120) } : {}), ...(anyOpen ? { week } : {}) };
}
