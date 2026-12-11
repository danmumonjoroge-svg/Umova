// src/pos-erp/pages/workspaces/MarketWorkspace.jsx
// Umova Market landing page for a shop: four cards, only the ones this person may use.
// Each live number comes from the same market functions the screens use; a failed one shows "—", never a made-up figure.
import React from 'react';
import { ClipboardList, Package, Star, Store } from 'lucide-react';
import { usePermissions } from '../../navigation/PermissionsContext';
import { marketService } from '../../services/marketService';
import { WorkspacePage, CardGrid, ActionCard, Stat, useStat } from '../../components/workspace/WorkspaceKit';

export default function MarketWorkspace() {
  const { canAny } = usePermissions();
  const canOrders = canAny(['sales.view', 'sales.create']);
  const canProducts = canAny(['products.manage']);
  const canShop = canAny(['settings.manage']);
  const toAnswer = useStat(async () => (canOrders ? (await marketService.orders('PLACED')).items.length : null), [canOrders]);
  const live = useStat(async () => (canProducts ? (await marketService.myListings()).filter((l) => l.on_show).length : null), [canProducts]);
  const unreplied = useStat(async () => { const d = await marketService.dashboard(90); return d?.exists ? d.unreplied : null; }, []);
  return (
    <WorkspacePage title="Umova Market" subtitle="Sell to shoppers near you. Orders, products and reviews.">
      <CardGrid>
        {canOrders && <ActionCard variant="feature" to="/pos/market/orders" icon={ClipboardList} title="Market Orders" stat={<Stat state={toAnswer} />} statLabel="need your answer" description="Accept, prepare and hand over shopper orders." action="Open Orders" />}
        {canProducts && <ActionCard to="/pos/market/products" icon={Package} title="My Market Products" stat={<Stat state={live} />} statLabel="on the market" description="Choose what shoppers can buy from you." action="Manage Products" />}
        {canShop && <ActionCard to="/pos/market/shop" icon={Store} title="My Market Shop" description="Your shop details, and how shoppers can receive goods." action="Open" />}
        {canOrders && <ActionCard to="/pos/market/reviews" icon={Star} title="Market Reviews" stat={<Stat state={unreplied} />} statLabel="to answer" description="See what shoppers say and reply." action="View Reviews" />}
      </CardGrid>
    </WorkspacePage>
  );
}
