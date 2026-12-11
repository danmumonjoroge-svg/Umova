// src/utils/phone.js
//
// One place that turns whatever is stored in members.phone into the international
// digits WhatsApp (wa.me) needs for Kenya: 254 + 9 digits, no "+" and no spaces.
//
// Accepted shapes (spaces, dashes, dots and brackets are ignored):
//   +254712345678   254712345678   00254712345678   0712345678   712345678   0112345678
//   +2540712345678  (country code typed together with the leading 0: the extra 0 is dropped)
//   "0712 345 678 / 0733 111 222"  (several numbers: the first one is used)
//   a plain number type (254712345678) as well as a string

const KE = "254";

export function formatPhone(input) {
  if (input === null || input === undefined) return "";

  // Use only the first number when a cell holds several ("a / b", "a, b", "a; b", "a or b").
  const first = String(input).split(/[\/,;]|\bor\b|\n/i)[0];
  let d = first.replace(/\D/g, "");
  if (!d) return "";

  if (d.startsWith("00")) d = d.slice(2);            // 00254… -> 254…

  if (d.startsWith(KE)) {
    d = d.slice(KE.length);                          // strip the country code, then tidy the rest
    if (d.startsWith("0")) d = d.slice(1);           // +254 0712… -> 712…
    return KE + d;
  }

  if (d.startsWith("0")) return KE + d.slice(1);     // 0712345678 -> 254712345678
  if (d.length === 9) return KE + d;                 // 712345678  -> 254712345678

  return d;                                          // anything else: leave as is (will fail validation)
}

// Kenyan mobile numbers: 254 followed by 7 or 1 and eight more digits.
export const isValidPhone = (input) => /^254[17]\d{8}$/.test(formatPhone(input));

// For showing on screen: +254 712 345 678
export function prettyPhone(input) {
  const p = formatPhone(input);
  if (!/^254\d{9}$/.test(p)) return input ? String(input) : "no phone";
  return `+${p.slice(0, 3)} ${p.slice(3, 6)} ${p.slice(6, 9)} ${p.slice(9)}`;
}
