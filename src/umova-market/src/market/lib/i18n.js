// English is the default and the fallback. Kiswahili is chosen with the EN | SW switch in the header and remembered.
// t('English text', { n: 3 }) returns the Kiswahili text when one exists, otherwise the English text; {n} placeholders are filled in.
import { SW } from './sw.js';
let lang = 'en';
try { const v = localStorage.getItem('um.lang'); if (v === 'sw' || v === 'en') lang = v; } catch { /* storage can be blocked */ }
export const getLang = () => lang;
export const setLang = (l) => { lang = l === 'sw' ? 'sw' : 'en'; try { localStorage.setItem('um.lang', lang); } catch { /* ignore */ } };
export function t(text, vars) {
  let s = (lang === 'sw' && SW[text]) || text;
  if (vars) for (const [k, v] of Object.entries(vars)) s = s.split(`{${k}}`).join(String(v));
  return s;
}
