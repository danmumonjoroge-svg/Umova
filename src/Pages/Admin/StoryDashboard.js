import React, { useCallback, useEffect, useState } from "react";
import { useNavigate, useParams } from "react-router-dom";
import { createStory, updateStory, deleteStory } from "../../services/storyService";
import { supabase } from "../../supabaseClient";
import { parseVideo } from "../../utils/storyVideo";
import {
  SectionCard, PrimaryButton, SecondaryButton, StatusBadge, EmptyState,
  LoadingState, ConfirmDialog, Banner, Tabs,
} from "./AdminUI";
import { Field } from "./AdminForm";
import "./AdminPages.css";
import "./StoryDashboard.css";

// One upload page, separate stories and videos for each system: /admin/stories/<key>
const PRODUCTS = [
  { key: "financial", label: "Financial" },
  { key: "chama", label: "Chama" },
  { key: "pos", label: "POS" },
  { key: "school", label: "Elimu" },
];
const MAX_MB = 50;
const EMPTY = { id: null, name: "", title: "", story: "" };
const productOf = (s) => s.product || "financial";

export default function StoryDashboard() {
  const navigate = useNavigate();
  const { product } = useParams();
  const current = PRODUCTS.find((p) => p.key === product) || PRODUCTS[0];

  const [stories, setStories] = useState(null); // null = loading
  const [form, setForm] = useState(EMPTY);
  const [photo, setPhoto] = useState(null);
  const [preview, setPreview] = useState(null);
  const [videoUrl, setVideoUrl] = useState("");
  const [videoFile, setVideoFile] = useState(null);
  const [busy, setBusy] = useState("");
  const [result, setResult] = useState(null);
  const [toDelete, setToDelete] = useState(null);
  const [round, setRound] = useState(0); // remounts the file inputs so they clear

  const video = parseVideo(videoUrl);
  const shown = (stories || []).filter((s) => productOf(s) === current.key);
  const editing = form.id !== null;
  const fail = (text) => setResult({ ok: false, text });

  const load = useCallback(async () => {
    const { data, error } = await supabase.from("member_stories").select("*").order("created_at", { ascending: false });
    if (error) setResult({ ok: false, text: `Could not load stories: ${error.message}` });
    setStories(data || []);
  }, []);

  useEffect(() => { load(); }, [load]);

  const reset = () => {
    setForm(EMPTY); setPhoto(null); setPreview(null); setVideoUrl(""); setVideoFile(null);
    setRound((r) => r + 1);
  };
  const openTab = (key) => {
    if (busy) return;
    reset(); setResult(null);
    navigate(`/admin/stories/${key}`, { replace: true });
  };
  const change = (e) => setForm({ ...form, [e.target.name]: e.target.value });

  const pickPhoto = (e) => {
    const f = e.target.files[0] || null;
    setPhoto(f);
    setPreview(f ? URL.createObjectURL(f) : stories?.find((s) => s.id === form.id)?.image_url || null);
  };

  const pickVideo = (e) => {
    const f = e.target.files[0] || null;
    if (f && f.size > MAX_MB * 1024 * 1024) {
      fail(`That video is over ${MAX_MB} MB. Shorten it, or put it on YouTube and paste the link.`);
      e.target.value = "";
      setVideoFile(null);
      return;
    }
    setResult(null);
    setVideoFile(f);
  };

  const uploadVideo = async () => {
    const ext = videoFile.name.split(".").pop().toLowerCase();
    const path = `${current.key}/${Date.now()}.${ext}`;
    const bucket = supabase.storage.from("story-videos");
    const { error } = await bucket.upload(path, videoFile, { contentType: videoFile.type });
    if (error) throw new Error(`Video upload failed: ${error.message}`);
    return bucket.getPublicUrl(path).data.publicUrl;
  };

  const save = async () => {
    if (!form.name.trim() || !form.title.trim() || !form.story.trim()) return fail("Enter the name, title and story first.");
    if (videoUrl.trim() && !video && !videoFile) return fail("That video link is not supported.");
    setBusy(videoFile ? "Uploading video…" : "Saving…");
    setResult(null);
    try {
      // upload first, so a failed upload leaves the form as it was
      const link = videoFile ? await uploadVideo() : videoUrl.trim();
      const fields = { file: photo, name: form.name, title: form.title, story: form.story };
      let { id } = form;

      if (editing) {
        await updateStory({ ...fields, id, existingImage: stories.find((s) => s.id === id)?.image_url });
      } else {
        await createStory(fields);
        const { data, error } = await supabase.from("member_stories").select("id")
          .eq("name", form.name).eq("title", form.title).order("created_at", { ascending: false }).limit(1);
        if (error || !data?.[0]) throw new Error("The story was created but could not be found. Check the list before trying again.");
        id = data[0].id;
        setForm((f) => ({ ...f, id })); // a retry now updates instead of creating a copy
      }

      const { error } = await supabase.from("member_stories")
        .update({ product: current.key, video_url: link || null }).eq("id", id);
      if (error) throw new Error(`Story saved, but its system and video were not: ${error.message}`);

      reset();
      setResult({ ok: true, text: `Saved to the ${current.label} page.` });
    } catch (err) {
      fail(err.message);
    } finally {
      await load();
      setBusy("");
    }
  };

  const startEdit = (s) => {
    reset(); setResult(null);
    setForm({ id: s.id, name: s.name || "", title: s.title || "", story: s.story || "" });
    setPreview(s.image_url);
    setVideoUrl(s.video_url || "");
    document.querySelector(".sd-form")?.scrollIntoView({ behavior: "smooth" });
  };

  const remove = async () => {
    setBusy("Deleting…");
    try {
      await deleteStory(toDelete.id);
      if (form.id === toDelete.id) reset();
      setResult({ ok: true, text: "Story deleted." });
    } catch (err) {
      fail(`Not deleted: ${err.message}`);
    }
    setToDelete(null);
    await load();
    setBusy("");
  };

  return (
    <div className="up-page">
      <p className="up-lead">
        Each system has its own stories and videos.{" "}
        <a href={`/product/${current.key}`} target="_blank" rel="noreferrer">View the {current.label} page</a>
      </p>

      <Tabs value={current.key} onChange={openTab}
        items={PRODUCTS.map((p) => ({ ...p, count: stories ? stories.filter((s) => productOf(s) === p.key).length : null }))} />

      <Banner result={result} onClose={() => setResult(null)} />

      <div className="sd-columns">
        <div className="sd-form">
          <SectionCard title={`${editing ? "Edit" : "New"} ${current.label} story`}>
            <div className="sd-fields">
              <Field label="Person’s name"><input name="name" value={form.name} onChange={change} /></Field>
              <Field label="Story title"><input name="title" value={form.title} onChange={change} /></Field>
              <Field label="Story" hint={`${form.story.length} characters`}>
                <textarea name="story" rows="6" value={form.story} onChange={change} />
              </Field>
              <Field label="Photo"><input key={`p${round}`} type="file" accept="image/*" onChange={pickPhoto} /></Field>
              {preview && <img className="sd-media" src={preview} alt="Preview" />}
              <Field label="Upload a video" hint={`MP4, WebM or MOV, up to ${MAX_MB} MB`}>
                <input key={`v${round}`} type="file" accept="video/mp4,video/webm,video/quicktime" onChange={pickVideo} />
              </Field>
              <Field label="Or paste a video link" hint="YouTube, Vimeo or a direct .mp4 link">
                <input type="url" value={videoUrl} disabled={!!videoFile} onChange={(e) => setVideoUrl(e.target.value)} />
              </Field>
              {video && !videoFile && (video.kind === "embed"
                ? <iframe className="sd-media" src={video.src} title="Video preview" allowFullScreen />
                : <video className="sd-media" src={video.src} controls preload="metadata" />)}
              <PrimaryButton block disabled={!!busy} onClick={save}>
                {busy || (editing ? "Update story" : `Publish to ${current.label}`)}
              </PrimaryButton>
              {editing && <SecondaryButton block disabled={!!busy} onClick={reset}>Cancel</SecondaryButton>}
            </div>
          </SectionCard>
        </div>

        <div>
          {stories === null && <LoadingState message="Loading stories…" />}
          {stories !== null && shown.length === 0 && (
            <SectionCard><EmptyState title={`No ${current.label} stories yet`} message="Add the first one with the form." /></SectionCard>
          )}
          <div className="sd-list">
            {shown.map((s) => (
              <SectionCard key={s.id} title={s.name} subtitle={s.title}
                actions={s.video_url ? <StatusBadge tone="success">Video</StatusBadge> : null}>
                {s.image_url && <img className="sd-photo" src={s.image_url} alt="" loading="lazy" />}
                <p className="sd-excerpt">{s.story}</p>
                <div className="sd-actions">
                  <SecondaryButton disabled={!!busy} onClick={() => startEdit(s)}>Edit</SecondaryButton>
                  <SecondaryButton disabled={!!busy} onClick={() => setToDelete(s)}>Delete</SecondaryButton>
                </div>
              </SectionCard>
            ))}
          </div>
        </div>
      </div>

      <ConfirmDialog open={!!toDelete} danger busy={!!busy} title="Delete this story?"
        message={toDelete ? `“${toDelete.title}” will be removed from the ${current.label} page for good.` : ""}
        confirmLabel="Delete" onConfirm={remove} onCancel={() => setToDelete(null)} />
    </div>
  );
}
