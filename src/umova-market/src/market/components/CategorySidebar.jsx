import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/index.js';
import { useAsync } from '../lib/useAsync.js';

const ICON = { groceries: '🛒', electronics: '💻', fashion: '👗', hardware: '🔧', home: '🏠', health: '💊', sports: '⚽', automotive: '🚗', baby: '🍼' };
export default function CategorySidebar({ active }) {
  const { data } = useAsync(() => api.categories(), []);
  return (
    <nav className="cats" aria-label={t('Categories')}>
      <h2 className="cats-title">{t('☰ All Categories')}</h2>
      <ul>
        {(data || []).map((c) => (
          <li key={c.slug}><Link className={active === c.slug ? 'on' : ''} to={`/search?category=${c.slug}`}><span aria-hidden>{ICON[c.slug] || '•'}</span> {t(c.name)}<i>›</i></Link></li>
        ))}
        <li><Link to="/search">{t('⋯ More')}</Link></li>
      </ul>
    </nav>
  );
}
