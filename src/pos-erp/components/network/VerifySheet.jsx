// src/pos-erp/components/network/VerifySheet.jsx
// Ask for the "Verified" badge. Nothing is uploaded here: each line says where a document already is (a file name or link you keep).
// A person at Umova checks them and approves or declines, with a reason. The business cannot mark itself verified.
import React, { useState } from 'react';
import { Loader2, Plus, Send, Trash2 } from 'lucide-react';
import Sheet, { fieldClass } from '../workspace/Sheet';
import { Notice } from '../CardKit';
import { Field, primaryBtn, ghostBtn } from './networkKit';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { DOC_KINDS, docsFromRows, mapNetworkError } from '../../utils/networkHelpers';

export default function VerifySheet({ onClose, onSaved }) {
  const [rows, setRows] = useState([{ kind: 'BUSINESS_REGISTRATION', ref: '' }]);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const setRow = (i, k, v) => setRows((rs) => rs.map((r, j) => (j === i ? { ...r, [k]: v } : r)));

  const send = singleFlight('verify-submit', async () => {
    setErr(null);
    const docs = docsFromRows(rows);
    if (docs.length === 0) return setErr('Add at least one document: say where the file is.');
    setBusy(true);
    try { await networkService.submitVerification(docs, note.trim() || null); onSaved?.(); onClose(); }
    catch (e) { setErr(mapNetworkError(e).message); } finally { setBusy(false); }
  });

  return (
    <Sheet title="Apply to be verified" onClose={onClose}>
      <p className="text-[12px] text-[#6F7461] mb-3">Tell us which documents prove your business. Type where each file is kept (a file name or a link). We check them and answer here.</p>
      {err && <Notice tone="bad">{err}</Notice>}
      {rows.map((r, i) => (
        <div key={i} className="mb-3 rounded-xl border border-[#E3DBB8] p-2.5">
          <div className="flex items-center gap-2 mb-2">
            <select aria-label={`Document ${i + 1} type`} value={r.kind} onChange={(e) => setRow(i, 'kind', e.target.value)} className={fieldClass}>
              {DOC_KINDS.map((k) => <option key={k.value} value={k.value}>{k.label}</option>)}
            </select>
            {rows.length > 1 && <button type="button" aria-label={`Remove document ${i + 1}`} onClick={() => setRows((rs) => rs.filter((_, j) => j !== i))} className="shrink-0 w-10 h-10 flex items-center justify-center text-[#A3352A]"><Trash2 size={16} /></button>}
          </div>
          <input aria-label={`Document ${i + 1} file or link`} value={r.ref} maxLength={300} onChange={(e) => setRow(i, 'ref', e.target.value)} placeholder="File name or link" className={fieldClass} />
        </div>
      ))}
      {rows.length < 10 && <button type="button" className={`${ghostBtn} mb-3`} onClick={() => setRows((rs) => [...rs, { kind: 'OTHER', ref: '' }])}><Plus size={16} /> Add another document</button>}
      <Field label="Anything we should know (optional)"><input value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} className={fieldClass} /></Field>
      <button type="button" className={primaryBtn} disabled={busy} onClick={send}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Send size={16} />} Send for checking</button>
    </Sheet>
  );
}
