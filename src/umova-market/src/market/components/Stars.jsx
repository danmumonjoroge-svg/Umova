import { t } from '../lib/i18n.js';
import React from 'react';
export default function Stars({ avg, count }) {
  if (avg == null) return <span className="muted small">{t('No reviews yet')}</span>;
  return <span className="stars" aria-label={`${avg} out of 5`}><span className="star">★</span> {avg}{count != null && <span className="muted"> ({Number(count).toLocaleString()})</span>}</span>;
}
