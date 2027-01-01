// src/Public/SitePhotosAdmin.js
// Upload page for the public-site photos, shown at /admin/site-photos (see App.js).
// The database (supabase/site_photos.sql) decides who may upload, not this page.

import React, { useCallback, useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../supabaseClient";
import { SectionCard, SecondaryButton, StatusBadge, EmptyState, LoadingState } from "../Pages/Admin/AdminUI";
import "../Pages/Admin/AdminPages.css";
import "./SitePhotosAdmin.css";

const BUCKET = "site-photos";
const SLOTS = [
  { slot: "hero", name: "Top photo", size: "1800 x 1200" },
  { slot: "school", name: "Elimu", size: "900 x 800" },
  { slot: "pos", name: "My Business", size: "900 x 800" },
  { slot: "chama", name: "Chama", size: "900 x 800" },
  { slot: "financial", name: "Finance", size: "900 x 800" },
  { slot: "market", name: "Umova Market", size: "900 x 800" },
];

// Shrinks very large camera photos so visitors on mobile data are not kept waiting.
// Small photos are never enlarged.
async function prepare(file) {
  const bitmap = await createImageBitmap(file);
  const scale = Math.min(1, 1800 / Math.max(bitmap.width, bitmap.height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(bitmap.width * scale);
  canvas.height = Math.round(bitmap.height * scale);
  const ctx = canvas.getContext("2d");
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.imageSmoothingQuality = "high";
  ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  const blob = await new Promise((done) => canvas.toBlob(done, "image/jpeg", 0.9));
  return { blob, width: bitmap.width };
}

export default function SitePhotosAdmin() {
  const [allowed, setAllowed] = useState(null); // null = checking
  const [rows, setRows] = useState({});
  const [busy, setBusy] = useState("");
  const [notes, setNotes] = useState({});
  const note = (slot, text, bad) => setNotes((n) => ({ ...n, [slot]: { text, bad } }));

  const load = useCallback(async () => {
    const { data } = await supabase.from("site_photos").select("slot, url, path");
    setRows(Object.fromEntries((data || []).map((r) => [r.slot, r])));
  }, []);

  useEffect(() => {
    supabase.rpc("is_site_editor").then(({ data, error }) => setAllowed(!error && data === true));
    load();
  }, [load]);

  const upload = async (slot, file) => {
    if (!file) return;
    setBusy(slot);
    note(slot, "Uploading...");
    try {
      const { blob, width } = await prepare(file);
      const path = `${slot}/${Date.now()}.jpg`;
      const files = supabase.storage.from(BUCKET);
      const up = await files.upload(path, blob, { contentType: "image/jpeg", cacheControl: "31536000" });
      if (up.error) throw up.error;
      const url = files.getPublicUrl(path).data.publicUrl;
      const saved = await supabase.from("site_photos").upsert({ slot, url, path, updated_at: new Date().toISOString() });
      if (saved.error) {
        await files.remove([path]);
        throw saved.error;
      }
      if (rows[slot]) await files.remove([rows[slot].path]);
      await load();
      note(slot, width < 800 ? `Saved, but this picture is only ${width}px wide and may look blurred.` : "Saved.", width < 800);
    } catch (err) {
      note(slot, `Not saved: ${err.message}`, true);
    }
    setBusy("");
  };

  const reset = async (slot) => {
    setBusy(slot);
    const { error } = await supabase.from("site_photos").delete().eq("slot", slot);
    if (error) note(slot, `Not removed: ${error.message}`, true);
    else {
      await supabase.storage.from(BUCKET).remove([rows[slot].path]);
      await load();
      note(slot, "Back to the built-in picture.");
    }
    setBusy("");
  };

  return (
    <div className="up-page">
      <p className="up-lead">
        Choose the pictures visitors see on the public homepage. <Link to="/">View homepage</Link>
      </p>
      {allowed === null && <LoadingState message="Checking your access..." />}
      {allowed === false && (
        <SectionCard>
          <EmptyState title="You can't change the photos yet" message="Add this account as a site editor (see supabase/site_photos.sql)." />
        </SectionCard>
      )}
      {allowed && (
        <div className="sp-grid">
          {SLOTS.map(({ slot, name, size }) => (
            <SectionCard key={slot} title={name} subtitle={`Best size: ${size} or larger`}
              actions={<StatusBadge tone={rows[slot] ? "success" : "neutral"}>{rows[slot] ? "Your photo" : "Built-in"}</StatusBadge>}>
              {rows[slot] ? <img className="sp-photo" src={rows[slot].url} alt={`Current ${name}`} /> : <div className="sp-photo sp-empty">Built-in picture</div>}
              <div className="sp-actions">
                <label className={`ua-btn ua-btn-primary ua-btn-block sp-upload ${busy ? "is-busy" : ""}`}>
                  {busy === slot ? "Please wait..." : "Choose photo"}
                  <input type="file" accept="image/jpeg,image/png,image/webp" disabled={!!busy} onChange={(e) => { upload(slot, e.target.files[0]); e.target.value = ""; }} />
                </label>
                {rows[slot] && <SecondaryButton block disabled={!!busy} onClick={() => reset(slot)}>Use built-in</SecondaryButton>}
              </div>
              {notes[slot] && <p role="status" className={notes[slot].bad ? "sp-note sp-bad" : "sp-note sp-good"}>{notes[slot].text}</p>}
            </SectionCard>
          ))}
        </div>
      )}
    </div>
  );
}
