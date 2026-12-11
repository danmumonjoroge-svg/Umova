// src/Public/PublicMembershipInfo.js  (route: /financial/membership)
//
// Membership information + the public APPLICATION FORM. A visitor fills in the form and it is saved as a
// PENDING row in `membership_applications` (name, national_id, phone, email, branch, status = "pending").
// Staff then see it under Admin > Members > Pending Applications, where Approve creates the member number
// (approve_membership_application) and Reject closes it. Nothing here creates a member by itself.

import React, { useRef, useState } from "react";
import { Link } from "react-router-dom";
import InfoShell from "./PublicFinanceInfo";
import { Icon } from "./PublicShared";
import { supabase } from "../supabaseClient";

const REQUIREMENTS = ["National ID", "Registration form", "Initial savings contribution"];
const STEPS = [
  ["Fill the application form", "Give your details below. It takes about two minutes."],
  ["We review it", "A member services officer checks your details and approves it."],
  ["Start saving", "You get your member number, set your password and make your first contribution."],
];
const BENEFITS = ["Access to loans", "Dividends", "A financial support system"];

const EMPTY = { name: "", national_id: "", phone: "", email: "", branch: "", agree: false, website: "" };

const Tick = () => (
  <span className="pf-tick">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7" /></svg>
  </span>
);

// Same rules the staff "Add member" form uses.
function validate(f) {
  const e = {};
  if (!f.name.trim() || f.name.trim().split(/\s+/).length < 2) e.name = "Enter your full name (first and last name).";
  if (!/^\d{7,8}$/.test(f.national_id.trim())) e.national_id = "National ID must be 7 or 8 digits.";
  if (f.phone.replace(/\D/g, "").length < 9) e.phone = "Enter a phone number, for example 0712 345 678.";
  if (!/^\S+@\S+\.\S+$/.test(f.email.trim())) e.email = "Enter a valid email address. We use it to activate your account.";
  if (!f.agree) e.agree = "Please confirm that the details are correct.";
  return e;
}

function Field({ label, error, hint, children }) {
  return (
    <label className={`pf-fld ${error ? "has-error" : ""}`}>
      <span>{label}</span>
      {children}
      {error ? <small className="pf-err" role="alert">{error}</small> : hint ? <small>{hint}</small> : null}
    </label>
  );
}

const PublicMembershipInfo = () => {
  const [form, setForm] = useState(EMPTY);
  const [errors, setErrors] = useState({});
  const [saving, setSaving] = useState(false);
  const [problem, setProblem] = useState("");
  const [done, setDone] = useState(null); // { name }
  const formRef = useRef(null);

  const set = (k) => (e) => {
    const v = e.target.type === "checkbox" ? e.target.checked : e.target.value;
    setForm((f) => ({ ...f, [k]: k === "national_id" ? String(v).replace(/\D/g, "") : v }));
    if (errors[k]) setErrors((x) => ({ ...x, [k]: undefined }));
  };

  const goApply = () => formRef.current && formRef.current.scrollIntoView({ behavior: "smooth", block: "start" });

  const submit = async (ev) => {
    ev.preventDefault();
    if (saving) return;
    setProblem("");

    if (form.website) { setDone({ name: form.name }); return; } // hidden spam trap: real people never fill it

    const v = validate(form);
    setErrors(v);
    if (Object.keys(v).length) return;

    setSaving(true);
    const { error } = await supabase.from("membership_applications").insert({
      name: form.name.trim(),
      national_id: form.national_id.trim(),
      phone: form.phone.trim(),
      email: form.email.trim().toLowerCase(),
      branch: form.branch.trim() || null,
      status: "pending",
    });
    setSaving(false);

    if (error) {
      const msg = String(error.message || "").toLowerCase();
      if (error.code === "23505" || msg.includes("duplicate")) {
        setProblem("There is already an application with this National ID or email. If it is yours, please wait for our reply, or contact member services.");
      } else if (error.code === "42501" || msg.includes("row-level security") || msg.includes("permission")) {
        setProblem("Online applications are not switched on yet. Please visit a branch or contact member services to apply.");
      } else {
        setProblem("We could not send your application. Check your internet and try again.");
      }
      return;
    }

    setDone({ name: form.name.trim() });
    setForm(EMPTY);
    setErrors({});
  };

  return (
    <InfoShell
      current="membership"
      kicker="Membership"
      title="Join a SACCO that works for you."
      intro="Any eligible individual willing to save and take part can join. Apply online below. It takes about two minutes."
    >
      <div className="pf-grid">
        <section className="pf-card is-feature pf-span3">
          <h2>Who can join</h2>
          <p>Any eligible individual willing to save and participate.</p>
          <button type="button" className="pf-apply-btn" onClick={goApply}>Apply now <Icon name="arrow" /></button>
        </section>

        <section className="pf-card pf-span3">
          <h2>Requirements</h2>
          <ul className="pf-checks">
            {REQUIREMENTS.map((t) => (<li key={t}><Tick />{t}</li>))}
          </ul>
        </section>

        <section className="pf-card pf-span4">
          <h2>How to join</h2>
          <ol className="pf-steps">
            {STEPS.map(([t, d], i) => (
              <li key={t}>
                <span className="pf-num">{i + 1}</span>
                <div><strong>{t}</strong><span>{d}</span></div>
              </li>
            ))}
          </ol>
        </section>

        <section className="pf-card pf-span2">
          <h2>Benefits</h2>
          <ul className="pf-checks">
            {BENEFITS.map((t) => (<li key={t}><Tick />{t}</li>))}
          </ul>
        </section>
      </div>

      {/* ================= APPLICATION ================= */}
      <section className="pf-apply" ref={formRef} id="apply" aria-labelledby="pf-apply-title">
        {done ? (
          <div className="pf-done" role="status">
            <span className="pf-done-icon"><Icon name="check" /></span>
            <h2>Thank you, {done.name.split(" ")[0]}. We have your application.</h2>
            <p>
              A member services officer will review it. When it is approved you will receive your <strong>member
              number</strong>. Then open the app, choose <strong>First Time Setup</strong>, enter your member number
              and National ID, and set your password.
            </p>
            <div className="pf-done-row">
              <Link to="/login" className="pf-btn pf-btn-gold">Go to sign in <Icon name="arrow" /></Link>
              <button type="button" className="pf-btn pf-btn-light" onClick={() => setDone(null)}>Apply for someone else</button>
            </div>
          </div>
        ) : (
          <>
            <h2 id="pf-apply-title">Apply for membership</h2>
            <p className="pf-apply-sub">Fields marked * are required. Your details are only used to process your application.</p>

            <form className="pf-form" onSubmit={submit} noValidate>
              <Field label="Full name *" error={errors.name}>
                <input type="text" autoComplete="name" value={form.name} onChange={set("name")} placeholder="e.g. Jane Wanjiku Mwangi" disabled={saving} />
              </Field>

              <div className="pf-two">
                <Field label="National ID *" error={errors.national_id} hint="7 or 8 digits">
                  <input type="text" inputMode="numeric" maxLength={8} autoComplete="off" value={form.national_id} onChange={set("national_id")} disabled={saving} />
                </Field>
                <Field label="Phone *" error={errors.phone} hint="We may reach you on WhatsApp or SMS">
                  <input type="tel" autoComplete="tel" value={form.phone} onChange={set("phone")} placeholder="0712 345 678" disabled={saving} />
                </Field>
              </div>

              <div className="pf-two">
                <Field label="Email *" error={errors.email} hint="Used to activate your account">
                  <input type="email" autoComplete="email" value={form.email} onChange={set("email")} placeholder="you@example.com" disabled={saving} />
                </Field>
                <Field label="Branch">
                  <input type="text" value={form.branch} onChange={set("branch")} placeholder="Your nearest branch (optional)" disabled={saving} />
                </Field>
              </div>

              {/* spam trap: hidden from people */}
              <div className="pf-trap" aria-hidden="true">
                <label>Leave this empty<input type="text" tabIndex={-1} autoComplete="off" value={form.website} onChange={set("website")} /></label>
              </div>

              <label className={`pf-agree ${errors.agree ? "has-error" : ""}`}>
                <input type="checkbox" checked={form.agree} onChange={set("agree")} disabled={saving} />
                <span>I confirm that the details above are correct and I want to join as a member.</span>
              </label>
              {errors.agree && <small className="pf-err" role="alert">{errors.agree}</small>}

              {problem && <p className="pf-problem" role="alert">{problem}</p>}

              <button type="submit" className="pf-btn pf-btn-main" disabled={saving}>
                {saving ? "Sending..." : <>Send my application <Icon name="arrow" /></>}
              </button>
              <p className="pf-fine">Already a member? <Link to="/login">Sign in or set up your password</Link>.</p>
            </form>
          </>
        )}
      </section>
    </InfoShell>
  );
};

export default PublicMembershipInfo;
