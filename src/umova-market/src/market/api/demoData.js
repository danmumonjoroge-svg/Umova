export const DEMO = {
  categories: [
    { slug: 'groceries', name: 'Groceries & Food' }, { slug: 'electronics', name: 'Electronics' }, { slug: 'fashion', name: 'Fashion & Beauty' },
    { slug: 'hardware', name: 'Hardware & Building' }, { slug: 'home', name: 'Home & Living' }, { slug: 'health', name: 'Health & Pharma' },
    { slug: 'sports', name: 'Sports & Outdoors' }, { slug: 'automotive', name: 'Automotive' }, { slug: 'baby', name: 'Baby & Kids' },
  ],
  places: [
    { name: 'Nairobi CBD', county: 'Nairobi', kind: 'TOWN', lat: -1.2864, lng: 36.8172 }, { name: 'Westlands', county: 'Nairobi', kind: 'AREA', lat: -1.2673, lng: 36.8112 },
    { name: 'Kikuyu', county: 'Kiambu', kind: 'TOWN', lat: -1.2461, lng: 36.6631 }, { name: 'Thika', county: 'Kiambu', kind: 'TOWN', lat: -1.0332, lng: 37.0693 },
    { name: 'Mombasa', county: 'Mombasa', kind: 'TOWN', lat: -4.0435, lng: 39.6682 }, { name: 'Nakuru', county: 'Nakuru', kind: 'TOWN', lat: -0.3031, lng: 36.08 },
  ],
  sellers: [
    { id: 's-juma', name: 'Juma Supermarket', type: 'Supermarket', town: 'Nairobi CBD', lat: -1.2864, lng: 36.8172, rating: 4.7, reviews: 842, collection: true, delivery: false, fee: null },
    { id: 's-mwangaza', name: 'Mwangaza Hardware', type: 'Hardware', town: 'Westlands', lat: -1.2673, lng: 36.8112, rating: 4.6, reviews: 128, collection: true, delivery: true, fee: 0 },
    { id: 's-greenways', name: 'Greenways Store', type: 'Supermarket', town: 'Nairobi CBD', lat: -1.2921, lng: 36.8219, rating: 4.5, reviews: 310, collection: true, delivery: true, fee: 100 },
    { id: 's-tulia', name: 'Tulia Mart', type: 'Supermarket', town: 'Kikuyu', lat: -1.2461, lng: 36.6631, rating: 4.6, reviews: 215, collection: true, delivery: true, fee: null },
  ],
  listings: [
    { id: 'l-oil-j', key: 'oil5l', title: 'Safi Cooking Oil 5L', brand: 'Safi', pack: '5L', category: 'groceries', seller: 's-juma', price: 1350, best: true, ageMin: 12 },
    { id: 'l-oil-m', key: 'oil5l', title: 'Safi Cooking Oil 5L', brand: 'Safi', pack: '5L', category: 'groceries', seller: 's-mwangaza', price: 1390, ageMin: 90 },
    { id: 'l-oil-t', key: 'oil5l', title: 'Safi Cooking Oil 5L', brand: 'Safi', pack: '5L', category: 'groceries', seller: 's-tulia', price: 1365, ageMin: 300 },
    { id: 'l-rice-m', key: 'rice2kg', title: 'Blue Band Rice 2kg', brand: 'Blue Band', pack: '2kg', category: 'groceries', seller: 's-mwangaza', price: 320, ageMin: 45 },
    { id: 'l-rice-j', key: 'rice2kg', title: 'Blue Band Rice 2kg', brand: 'Blue Band', pack: '2kg', category: 'groceries', seller: 's-juma', price: 330, ageMin: 20 },
    { id: 'l-milk-g', key: 'milk1l', title: 'Brookside Milk 1L', brand: 'Brookside', pack: '1L', category: 'groceries', seller: 's-greenways', price: 120, ageMin: 30 },
    { id: 'l-milk-j', key: 'milk1l', title: 'Brookside Milk 1L', brand: 'Brookside', pack: '1L', category: 'groceries', seller: 's-juma', price: 125, ageMin: 30 },
    { id: 'l-sug-t', key: 'sugar2kg', title: 'KENSUGAR Sugar 2kg', brand: 'KenSugar', pack: '2kg', category: 'groceries', seller: 's-tulia', price: 290, ageMin: 60 },
    { id: 'l-sug-m', key: 'sugar2kg', title: 'KENSUGAR Sugar 2kg', brand: 'KenSugar', pack: '2kg', category: 'groceries', seller: 's-mwangaza', price: 292, ageMin: 60,
      tiers: [{ min_qty: 10, unit_price: 270, kind: 'BULK' }] },
  ],
  transporters: [
    { transporter_id: 'tr-peter', near: ['s-juma', 's-greenways'], name: 'Peter Kamau', vehicle_type: 'BODA', vehicle_reg: 'KMDA 123A', load_kg: 100, base_town: 'Nairobi CBD', rating: { avg: 4.8, count: 61 }, distance_km: 0.5, distance_kind: 'STRAIGHT_LINE', jobs_completed: 74 },
    { transporter_id: 'tr-wanjiku', near: ['s-juma', 's-mwangaza', 's-greenways'], name: 'Wanjiku Movers', vehicle_type: 'PICKUP', vehicle_reg: 'KDB 482F', load_kg: 1000, base_town: 'Westlands', rating: { avg: 4.6, count: 38 }, distance_km: 2.5, distance_kind: 'STRAIGHT_LINE', jobs_completed: 45 },
    { transporter_id: 'tr-omondi', near: ['s-mwangaza', 's-tulia'], name: 'Omondi Haulage', vehicle_type: 'VAN', vehicle_reg: 'KCX 719C', load_kg: 1500, base_town: 'Kikuyu', rating: { avg: null, count: 0 }, distance_km: 4, distance_kind: 'STRAIGHT_LINE', jobs_completed: 0 },
  ],
  reviews: [{ overall: 5, comment: 'Quick and fair', created_at: '2026-12-01', reply: 'Thank you!' }],
  insights: {
    ok: true, total_spend: 18450, completed_orders: 24, average_order_value: 769, repeat_purchase_rate: 68, top_category: { name: 'Groceries', slug: 'groceries' },
    estimated_savings: 1240, discount_savings: 310, estimated_savings_note: 'Estimated against the average price of other shops that had the same item at the time.',
    by_category: [{ name: 'Groceries', spend: 12400 }, { name: 'Hardware', spend: 3600 }, { name: 'Home', spend: 2450 }],
    by_month: [{ month: '2026-07', spend: 2100 }, { month: '2026-08', spend: 2800 }, { month: '2026-09', spend: 3300 }, { month: '2026-10', spend: 3900 }, { month: '2026-11', spend: 3150 }, { month: '2026-12', spend: 3200 }],
    frequent_products: [{ title: 'Brookside Milk 1L', times: 8 }, { title: 'Bread', times: 6 }, { title: 'Cooking Oil 5L', times: 5 }],
    fulfilment: { COLLECTION: 15, SELLER_DELIVERY: 9 },
  },
};
