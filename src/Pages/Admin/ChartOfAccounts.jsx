import { useEffect, useMemo, useState } from "react";
import { supabase } from "../../supabaseClient";
import { useNavigate } from "react-router-dom";

// ================= YOUR WORDS: change labels, hints and suggestions here =================
// "type" and "normal" must match the database rules, so only edit labels and examples.
const GROUPS = {
  Assets: { label: "Assets (what we own or are owed)", type: "asset", normal: "Debit",
    examples: ["Cash at Bank", "Loans to Members"] },
  Liabilities: { label: "Liabilities (what we owe)", type: "liability", normal: "Credit",
    examples: ["Member Deposits", "Interest Payable on Deposits"] },
  Equity: { label: "Equity (members' and owners' funds)", type: "equity", normal: "Credit",
    examples: ["Share Capital", "Retained Earnings"] },
  Income: { label: "Income (money earned)", type: "income", normal: "Credit",
    examples: ["Interest on Loans to Members", "Loan Processing Fees"] },
  Expenses: { label: "Expenses (money spent)", type: "expense", normal: "Debit",
    examples: ["Interest on Member Deposits", "Bank Charges"] },
};
const groupOf = (type) => Object.keys(GROUPS).find((key) => GROUPS[key].type === type);

// +1 when debits increase the balance, -1 when credits do.
const signOf = (normal) => (normal === "Credit" ? -1 : 1);

const EMPTY = { id: null, code: "", name: "", group: "Income", active: true };

// Supabase returns at most 1000 rows per request by default, so read in pages.
const fetchAll = async (table, key) => {
  const rows = [];
  for (;;) {
    const { data, error } = await supabase
      .from(table)
      .select("*")
      .order(key)
      .range(rows.length, rows.length + 999);
    if (error) throw error;
    if (!data.length) return rows;
    rows.push(...data);
  }
};

const format = (n) =>
  Number(n || 0).toLocaleString(undefined, {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });

export default function ChartOfAccounts() {
  const [accounts, setAccounts] = useState([]);
  const [ledger, setLedger] = useState([]);
  const [search, setSearch] = useState("");
  const [form, setForm] = useState(null); // null = closed
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const navigate = useNavigate();

  const fetchData = async () => {
    try {
      const [coa, gl] = await Promise.all([
        fetchAll("chart_of_accounts", "id"),
        fetchAll("general_ledger", "cod"),
      ]);
      setAccounts(coa);
      setLedger(gl);
    } catch (e) {
      setError(`Could not load accounts: ${e.message}`);
    }
  };

  useEffect(() => {
    fetchData();
  }, []);

  // ================= BALANCES =================
  const totals = useMemo(() => {
    const map = {};
    const add = (id, side, amt) => {
      if (id == null) return;
      map[id] = map[id] || { debit: 0, credit: 0 };
      map[id][side] += amt;
    };
    ledger.forEach((tx) => {
      const amt = Number(tx.amount || 0);
      add(tx.debit_account_id, "debit", amt);
      add(tx.credit_account_id, "credit", amt);
    });
    return map;
  }, [ledger]);

  const getBalance = (acc) => {
    const { debit, credit } = totals[acc.id] || { debit: 0, credit: 0 };
    const sign = signOf(acc.normal_balance || GROUPS[groupOf(acc.type)]?.normal);
    return { debit, credit, balance: (debit - credit) * sign };
  };

  // ================= GROUP + SEARCH =================
  const term = search.toLowerCase();
  const visible = accounts
    .filter((a) => `${a.account_code} ${a.name}`.toLowerCase().includes(term))
    .sort((a, b) => a.account_code.localeCompare(b.account_code, undefined, { numeric: true }));

  // ================= ADD / EDIT =================
  const openEdit = (acc) => {
    setError("");
    setForm({ id: acc.id, code: acc.account_code, name: acc.name,
      group: groupOf(acc.type), active: acc.is_active !== false });
  };

  const save = async () => {
    const code = form.code.trim();
    const name = form.name.trim();
    if (!code || !name) return setError("Enter both a code and a name.");

    const clash = accounts.find(
      (a) =>
        a.id !== form.id &&
        (a.account_code.toLowerCase() === code.toLowerCase() ||
          a.name.toLowerCase() === name.toLowerCase())
    );
    if (clash) return setError(`Already used by ${clash.account_code} ${clash.name}.`);

    const current = accounts.find((a) => a.id === form.id);
    const values = { account_code: code, name, is_active: form.active };

    // Only change type and normal balance for new accounts or a changed group.
    if (!current || groupOf(current.type) !== form.group) {
      values.type = GROUPS[form.group].type;
      values.normal_balance = GROUPS[form.group].normal;
    }
    // The id column has no auto-numbering: use the code if it is a free number.
    if (!current) {
      const num = Number(code);
      const usable = Number.isInteger(num) && num > 0 && num <= 2147483647 &&
        !accounts.some((a) => a.id === num);
      values.id = usable ? num : Math.max(0, ...accounts.map((a) => a.id)) + 1;
    }

    setSaving(true);
    setError("");
    const table = supabase.from("chart_of_accounts");
    const { data, error: saveError } = current
      ? await table.update(values).eq("id", form.id).select()
      : await table.insert(values).select();
    setSaving(false);

    if (saveError) return setError(`Not saved: ${saveError.message}`);
    if (!data?.length) return setError("Not saved. Check your permission to change accounts.");

    setForm(null);
    fetchData();
  };

  const field = "w-full p-2 border rounded";

  return (
    <div className="min-h-screen bg-gray-100 p-6">
      <div className="bg-white p-5 rounded-xl shadow mb-6">
        <h1 className="text-2xl font-bold text-gray-800">Chart of Accounts</h1>
        <p className="text-sm text-gray-500">
          The accounts where your money is recorded. Name them in your own words.
        </p>
      </div>

      <div className="mb-4 flex flex-col md:flex-row gap-3 md:justify-between">
        <input
          placeholder="Search account code or name..."
          className="w-full md:w-1/3 p-2 border rounded"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
        <button
          onClick={() => { setError(""); setForm(EMPTY); }}
          className="bg-blue-600 hover:bg-blue-700 text-white px-4 py-2 rounded"
        >
          Add account
        </button>
      </div>

      {error && (
        <p role="alert" className="mb-4 p-3 rounded bg-red-50 text-red-700">{error}</p>
      )}

      {form && (
        <div className="bg-white p-4 rounded-xl shadow mb-6 grid gap-3 md:grid-cols-3">
          <h2 className="font-bold md:col-span-3">
            {form.id == null ? "Add account" : "Edit account"}
          </h2>
          <label className="text-sm">
            Group
            <select className={field} value={form.group} disabled={!!totals[form.id]}
              onChange={(e) => setForm({ ...form, group: e.target.value })}>
              {Object.entries(GROUPS).map(([key, g]) => (
                <option key={key} value={key}>{g.label}</option>
              ))}
            </select>
          </label>
          <label className="text-sm">
            Code
            <input className={field} value={form.code}
              onChange={(e) => setForm({ ...form, code: e.target.value })} />
          </label>
          <label className="text-sm">
            Account name
            <input className={field} value={form.name} list="account-examples"
              placeholder="Type your own name"
              onChange={(e) => setForm({ ...form, name: e.target.value })} />
            <datalist id="account-examples">
              {GROUPS[form.group].examples.map((x) => <option key={x} value={x} />)}
            </datalist>
          </label>
          <label className="text-sm md:col-span-3 flex items-center gap-2">
            <input type="checkbox" checked={form.active}
              onChange={(e) => setForm({ ...form, active: e.target.checked })} />
            Active (in use)
          </label>
          <div className="md:col-span-3 flex gap-2">
            <button onClick={save} disabled={saving}
              className="bg-blue-600 text-white px-4 py-2 rounded disabled:opacity-50">
              {saving ? "Saving..." : "Save account"}
            </button>
            <button onClick={() => { setForm(null); setError(""); }}
              className="px-4 py-2 rounded border">
              Cancel
            </button>
          </div>
        </div>
      )}

      {Object.keys(GROUPS).map((key) => {
        const list = visible.filter((a) => groupOf(a.type) === key);
        if (!list.length) return null;

        return (
          <div key={key} className="mb-8">
            <div className="flex justify-between items-center bg-white p-4 rounded-xl shadow mb-3">
              <h2 className="font-bold text-lg">{GROUPS[key].label}</h2>
              <span className="text-sm font-semibold text-gray-600">
                Total: {format(list.reduce((sum, a) => {
                  const { debit, credit } = getBalance(a);
                  return sum + (debit - credit) * signOf(GROUPS[key].normal);
                }, 0))}
              </span>
            </div>

            <div className="bg-white rounded-xl shadow overflow-x-auto">
              <table className="w-full text-sm">
                <thead className="bg-gray-200">
                  <tr>
                    <th className="p-3 text-left">Code</th>
                    <th className="p-3 text-left">Account Name</th>
                    <th className="p-3 text-right">Debit</th>
                    <th className="p-3 text-right">Credit</th>
                    <th className="p-3 text-right">Balance</th>
                    <th className="p-3">Action</th>
                  </tr>
                </thead>
                <tbody>
                  {list.map((acc) => {
                    const bal = getBalance(acc);
                    return (
                      <tr key={acc.id} className="border-b hover:bg-gray-50">
                        <td className="p-3 font-mono">{acc.account_code}</td>
                        <td className="p-3 font-medium">
                          {acc.name}
                          {acc.system_account && <span className="ml-2 text-xs text-gray-500">(system)</span>}
                          {acc.is_active === false && <span className="ml-2 text-xs text-red-600">(inactive)</span>}
                        </td>
                        <td className="p-3 text-right">{format(bal.debit)}</td>
                        <td className="p-3 text-right">{format(bal.credit)}</td>
                        <td className="p-3 text-right font-bold">{format(bal.balance)}</td>
                        <td className="p-3 text-center whitespace-nowrap">
                          <button onClick={() => openEdit(acc)}
                            className="border px-3 py-1 rounded mr-2">
                            Edit
                          </button>
                          <button onClick={() => navigate(`/admin/account-ledger/${acc.id}`)}
                            className="bg-blue-600 hover:bg-blue-700 text-white px-3 py-1 rounded">
                            Ledger
                          </button>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
        );
      })}
    </div>
  );
}
