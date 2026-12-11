import { t } from './i18n.js';
export const kes = (n) => 'KES ' + Number(n ?? 0).toLocaleString('en-KE', { maximumFractionDigits: 2 });
export const km = (d) => (d == null ? null : `${d} km`);
export const ago = (iso) => {
  if (!iso) return '';
  const m = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 60000));
  if (m < 60) return t('{n} min ago', { n: m });
  if (m < 1440) return t('{n} h ago', { n: Math.round(m / 60) });
  return t('{n} d ago', { n: Math.round(m / 1440) });
};
export const newRef = () => 'W-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 8);
