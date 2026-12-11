import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { useStore } from '../lib/store.jsx';
import { kes } from '../lib/format.js';
import ComparisonPanel from '../components/ComparisonPanel.jsx';

export default function Basket() {
  const { basket, setQty, remove, subtotal } = useStore();
  const groups = basket.reduce((m, l) => ((m[l.seller_id] ||= { name: l.seller_name, lines: [] }).lines.push(l), m), {});
  if (!basket.length) return <main className="page"><h1>{t('Your basket')}</h1><p className="muted">{t('It is empty.')} <Link to="/search">{t('Find something')}</Link>.</p></main>;
  return (
    <main className="page">
      <h1>{t('Your basket')}</h1>
      {Object.entries(groups).map(([id, g]) => (
        <section key={id} className="card"><h2><Link to={`/shop/${id}`}>{g.name}</Link></h2>
          {g.lines.map((l) => (
            <div key={l.listing_id} className="row line"><span>{l.title}<br /><span className="muted small">{kes(l.unit_price)} {t('each')}</span></span>
              <span className="row gap"><button aria-label={`Fewer ${l.title}`} onClick={() => setQty(l.listing_id, l.qty - 1)}>−</button><b>{l.qty}</b><button aria-label={`More ${l.title}`} onClick={() => setQty(l.listing_id, l.qty + 1)}>+</button>
                <span className="amt2">{kes(l.unit_price * l.qty)}</span><button className="link" onClick={() => remove(l.listing_id)}>{t('Remove')}</button></span></div>))}
        </section>))}
      <p className="row strong big2"><span>{t('Goods total')}</span><span>{kes(subtotal)}</span></p>
      <p className="muted small">{t('Delivery is not included. Shops that publish a delivery fee show it at checkout; otherwise the shop agrees it with you.')}</p>
      <ComparisonPanel compact />
      <Link className="btn orange wide" to="/checkout">{t('Continue to checkout')}</Link>
    </main>
  );
}
