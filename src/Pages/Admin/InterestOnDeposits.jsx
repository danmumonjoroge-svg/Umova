import { useCallback, useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";
import { saveText } from "../../utils/saveFile";
import { Page, SectionCard } from "./AdminUI";
import { Field } from "./AdminForm";

const money = (n) =>
  Number(n || 0).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const year = new Date().getFullYear();
const plain = "ua-btn ua-btn-secondary";
const primary = "ua-btn ua-btn-primary";

export default function InterestOnDeposits() {
  const [form, setForm] = useState({ from: `${year}-01-01`, to: `${year}-12-31`, rate: "", tax: "" });
  const [batches, setBatches] = useState([]);
  const [batch, setBatch] = useState(null);
  const [lines, setLines] = useState([]);
  const [search, setSearch] = useState("");
  const [showAverage, setShowAverage] = useState(true);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  const loadBatches = useCallback(async () => {
    const { data, error } = await supabase
      .from("interest_batches").select("*").order("created_at", { ascending: false });
    if (error) throw error;
    setBatches(data);
    return data;
  }, []);

  const open = async (b) => {
    const all = [];
    for (;;) {
      const { data, error } = await supabase
        .from("interest_lines").select("*").eq("batch_id", b.id)
        .order("member_no").range(all.length, all.length + 999);
      if (error) throw error;
      if (!data.length) break;
      all.push(...data);
    }
    setBatch(b);
    setLines(all);
  };

  // Runs one action, shows any database error, and blocks double clicks.
  const run = async (action) => {
    setBusy(true);
    setMessage("");
    try { await action(); } catch (e) { setMessage(e.message); }
    setBusy(false);
  };

  const call = async (name, args) => {
    const { data, error } = await supabase.rpc(name, args);
    if (error) throw error;
    return data;
  };

  const reopen = async (id) => {
    const list = await loadBatches();
    await open(list.find((b) => b.id === id));
  };

  useEffect(() => { loadBatches().catch((e) => setMessage(e.message)); }, [loadBatches]);

  const generate = () => run(async () => {
    if (!form.from || !form.to || !form.rate || form.tax === "") {
      throw new Error("Enter both dates, the interest rate and the tax rate.");
    }
    const id = await call("interest_generate",
      { p_from: form.from, p_to: form.to, p_rate: Number(form.rate), p_tax_rate: Number(form.tax) });
    await reopen(id);
  });

  const adjust = (line, excluded) => {
    let gross = null;
    if (excluded === null) {
      const value = window.prompt(`New gross interest for ${line.member_no}`, line.gross);
      if (value === null) return;
      if (value.trim() === "" || !(Number(value) >= 0)) return setMessage("Enter an amount of zero or more.");
      gross = Number(value);
    }
    const reason = window.prompt("Reason for this change");
    if (!reason?.trim()) return;
    run(async () => {
      await call("interest_adjust",
        { p_batch: batch.id, p_member: line.member_no, p_gross: gross, p_excluded: excluded, p_reason: reason });
      await open(batch);
    });
  };

  const included = lines.filter((l) => !l.excluded);
  const total = (key) => included.reduce((sum, l) => sum + Number(l[key]), 0);

  const post = () => {
    const typed = window.prompt(
      `Post interest for ${included.length} members?\nGross ${money(total("gross"))}\nTax ${money(total("tax"))}\n` +
      `Net ${money(total("net"))}\nType POST to confirm.`);
    if (typed !== "POST") return;
    run(async () => {
      await call("interest_post", { p_batch: batch.id });
      await reopen(batch.id);
      setMessage("Interest posted.");
    });
  };

  const exportCsv = () => {
    const cell = (v) => {
      let t = String(v ?? "");
      if (typeof v !== "number" && /^[=+\-@]/.test(t)) t = `'${t}`;
      return `"${t.replace(/"/g, '""')}"`;
    };
    const rows = [["Member No", "Name", "Average Balance", "Calculated", "Gross", "Tax", "Net", "Excluded", "Reason"],
      ...lines.map((l) => [l.member_no, l.member_name, l.average_balance, l.calculated, l.gross, l.tax,
        l.net, l.excluded ? "Yes" : "No", l.reason])];
    run(() => saveText(rows.map((r) => r.map(cell).join(",")).join("\n"),
      `Interest_${batch.from_date}_${batch.to_date}.csv`));
  };

  const draft = batch?.status === "draft";
  const shown = lines.filter((l) =>
    `${l.member_no} ${l.member_name || ""}`.toLowerCase().includes(search.toLowerCase()));
  const input = (key, label, type) => (
    <Field label={label}>
      <input type={type} step="0.01" value={form[key]}
        onChange={(e) => setForm({ ...form, [key]: e.target.value })} />
    </Field>
  );

  return (
    <Page intro="Generate a draft, check it, then post. Nothing reaches member accounts until you post.">
      <SectionCard title="New calculation">
      <div className="grid gap-3 md:grid-cols-5 items-end">
        {input("from", "Start date", "date")}
        {input("to", "End date", "date")}
        {input("rate", "Annual interest %", "number")}
        {input("tax", "Withholding tax %", "number")}
        <button className={primary} disabled={busy} onClick={generate}>Generate draft</button>
      </div>
      </SectionCard>

      {message && <p role="status" className="p-3 rounded bg-yellow-50">{message}</p>}

      <SectionCard title="History">
      <label className="ua-field">
        <select aria-label="Past calculations" value={batch?.id || ""} disabled={busy}
          onChange={(e) => { const b = batches.find((x) => x.id === e.target.value); if (b) run(() => open(b)); }}>
          <option value="">Choose a calculation</option>
          {batches.map((b) => (
            <option key={b.id} value={b.id}>
              {b.from_date} to {b.to_date} at {b.annual_rate}% ({b.status}, made {new Date(b.created_at).toLocaleString()})
            </option>
          ))}
        </select>
      </label>
      </SectionCard>

      {batch && (
        <SectionCard title="Schedule">
        <div className="space-y-3">
          <p className="font-semibold">
            {batch.status.toUpperCase()}: {included.length} members, gross {money(total("gross"))},
            tax {money(total("tax"))} ({batch.tax_rate}%), net {money(total("net"))}
          </p>
          <div className="flex flex-wrap gap-3 items-center">
            <span className="ua-field"><input aria-label="Search member" placeholder="Search member" value={search} onChange={(e) => setSearch(e.target.value)} /></span>
            <label className="text-sm">
              <input type="checkbox" checked={showAverage} onChange={(e) => setShowAverage(e.target.checked)} /> Average balance
            </label>
            <button className={plain} onClick={exportCsv}>Export CSV</button>
            {draft && <button className={primary} disabled={busy || !included.length} onClick={post}>Post interest</button>}
          </div>
          <div className="overflow-x-auto">
            <table className="ua-table w-full">
              <thead>
                <tr>
                  <th className="p-2 text-left">Member</th>
                  {showAverage && <th className="p-2 text-right">Average balance</th>}
                  <th className="p-2 text-right">Calculated</th>
                  <th className="p-2 text-right">Gross</th>
                  <th className="p-2 text-right">Tax</th>
                  <th className="p-2 text-right">Net</th>
                  <th className="p-2">Action</th>
                </tr>
              </thead>
              <tbody>
                {shown.map((l) => (
                  <tr key={l.member_no} className={`border-b ${l.excluded ? "opacity-50" : ""}`}>
                    <td className="p-2">{l.member_no} {l.member_name}
                      {l.reason && <small className="block">{l.excluded ? "Excluded: " : "Note: "}{l.reason}</small>}
                    </td>
                    {showAverage && <td className="p-2 text-right">{money(l.average_balance)}</td>}
                    {["calculated", "gross", "tax", "net"].map((k) => (
                      <td key={k} className="p-2 text-right">{money(l[k])}</td>
                    ))}
                    <td className="p-2 whitespace-nowrap">
                      {draft && (
                        <>
                          <button className={`${plain} mr-2`} disabled={busy} onClick={() => adjust(l, null)}>Edit</button>
                          <button className={plain} disabled={busy} onClick={() => adjust(l, !l.excluded)}>
                            {l.excluded ? "Reinstate" : "Exclude"}
                          </button>
                        </>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
        </SectionCard>
      )}
    </Page>
  );
}
