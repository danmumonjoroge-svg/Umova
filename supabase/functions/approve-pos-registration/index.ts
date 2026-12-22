// supabase/functions/approve-pos-registration/index.ts
//
// Called by POSRegistrationRequests.js (admin approval UI). This is the
// ONLY place a pending pos_registration_requests row turns into an
// actual login-capable account.
//
// action: "approve" | "reject"

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// Without these the browser blocks the call (CORS).
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const text = (message: string, status: number) =>
  new Response(message, { status, headers: cors });
const json = (body: unknown) =>
  new Response(JSON.stringify(body), { headers: { ...cors, "Content-Type": "application/json" } });

async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return text("Method not allowed", 405);

  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  if (!token) return text("Missing auth token", 401);

  const { requestId, action, reviewNotes } = await req.json();
  if (!requestId || !["approve", "reject"].includes(action)) return text("Invalid request", 400);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  const { data: { user }, error: userErr } = await supabase.auth.getUser(token);
  if (userErr || !user) return text("Invalid session", 401);

  const { data: caller } = await supabase
    .from("users").select("role, status").eq("auth_user_id", user.id).maybeSingle();
  const callerRole = String(caller?.role ?? "").toLowerCase();
  const callerStatus = String(caller?.status ?? "active").toLowerCase();
  if (!["admin", "superadmin", "manager"].includes(callerRole) || ["inactive", "suspended"].includes(callerStatus)) {
    return text("You are not authorized to review registrations.", 403);
  }

  const { data: reqRow, error: reqErr } = await supabase
    .from("pos_registration_requests").select("*").eq("id", requestId).maybeSingle();
  if (reqErr || !reqRow) return text("Request not found", 404);
  if (reqRow.status !== "pending") return text("Request already reviewed", 409);

  const review = {
    reviewed_by: user.id,
    reviewed_at: new Date().toISOString(),
    review_notes: reviewNotes ?? null,
  };

  if (action === "reject") {
    const { error } = await supabase.from("pos_registration_requests")
      .update({ status: "rejected", ...review }).eq("id", requestId).eq("status", "pending");
    if (error) return text(`Could not reject: ${error.message}`, 500);
    return json({ ok: true, status: "rejected" });
  }

  // ---- approve ----

  // Nobody may grant a role above their own.
  const wanted = String(reqRow.requested_role ?? "").toLowerCase();
  if (
    (wanted === "superadmin" && callerRole !== "superadmin") ||
    (wanted === "admin" && callerRole === "manager")
  ) {
    return text(`You are not allowed to approve a ${wanted} account.`, 403);
  }

  // 1. Create the login.
  const { data: newAuthUser, error: createErr } = await supabase.auth.admin.createUser({
    email: reqRow.email,
    email_confirm: true,
  });
  if (createErr || !newAuthUser?.user) return text(`Could not create account: ${createErr?.message}`, 500);

  // 2. Next UI-XXXX number (only UI- numbers count).
  const { data: lastUser } = await supabase
    .from("users").select("member_no").like("member_no", "UI-%")
    .order("member_no", { ascending: false }).limit(1).maybeSingle();
  const nextNum = lastUser?.member_no ? parseInt(String(lastUser.member_no).slice(3), 10) + 1 : 1;
  const memberNo = `UI-${String(nextNum).padStart(4, "0")}`;

  // 3. Staff record. If it fails, remove the login so approval can be retried.
  const { error: insertErr } = await supabase.from("users").insert({
    member_no: memberNo,
    name: reqRow.full_name,
    email: reqRow.email,
    role: reqRow.requested_role,
    status: "active",
    auth_user_id: newAuthUser.user.id,
  });
  if (insertErr) {
    await supabase.auth.admin.deleteUser(newAuthUser.user.id);
    return text(`Staff record failed, nothing was created: ${insertErr.message}`, 500);
  }

  // 4. Close the request.
  const { error: closeErr } = await supabase.from("pos_registration_requests")
    .update({ status: "approved", created_user_id: newAuthUser.user.id, ...review }).eq("id", requestId);
  if (closeErr) console.error("[approve-pos-registration] close request error:", closeErr.message);

  // 5. Send the set-password email.
  const { error: mailErr } = await supabase.auth.resetPasswordForEmail(reqRow.email);
  if (mailErr) console.error("[approve-pos-registration] set-password email error:", mailErr.message);

  return json({ ok: true, status: "approved", memberNo, emailSent: !mailErr });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    return await handle(req);
  } catch (e) {
    console.error("[approve-pos-registration]", e);
    return text("Something went wrong. Check the function logs.", 500);
  }
});
