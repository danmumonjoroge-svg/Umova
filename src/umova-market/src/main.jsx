import React from 'react';
import { createRoot } from 'react-dom/client';
import MarketApp from './market/MarketApp.jsx';
import './market/styles/market.css';
createRoot(document.getElementById('root')).render(<MarketApp />);
