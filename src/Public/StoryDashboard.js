import React, { useEffect, useState } from "react";
import { createStory, updateStory, deleteStory } from "../../services/storyService";
import { supabase } from "../../supabaseClient";
import { parseVideo } from "../../utils/storyVideo";
import "./StoryDashboard.css";
import "./StoryTabs.css";

// One upload page, separate stories and videos for each system.
const PRODUCTS = [
  { key: "financial", name: "Financial", path: "/product/financial" },
  { key: "chama", name: "Chama", path: "/product/chama" },
  { key: "pos", name: "POS", path: "/product/pos" },
  { key: "school", name: "Elimu", path: "/product/school" },
];
const MAX_MB = 50;
const EMPTY = { id: null, name: "", title: "", story: "" };
const productOf = (s) => s.product || "financial";

export default function StoryDashboard() {
  const [stories, setStories] = useState([]);
  const [tab, setTab] = useState("financial");
  const [form, setForm] = useState(EMPTY);
  const [file, setFile] = useState(null);
  const [preview, setPreview] = useState(null);
  const [videoUrl, setVideoUrl] = useState("");
  const [videoFile, setVideoFile] = useState(null);
  const [busy, setBusy] = useState("");
  const [message, setMessage] = useState(null);
  const [round, setRound] = useState(0); // remounts the file inputs so they clear

  const video = parseVideo(videoUrl);
  const current = PRODUCTS.find((p) => p.key === tab);
  const shown = stories.filter((s) => productOf(s) === tab);
  const editing = form.id !== null;

  const fetchStories = async () => {
    const { data, error } = await supabase.from("member_stories").select("*").order("created_at", { ascending: false });
    if (error) setMessage({ bad: true, text: `Could not load stories: ${error.message}` });
    else setStories(data || []);
  };

  useEffect(() => { fetchStories(); }, []);

  const reset = () => {
    setForm(EMPTY); setFile(null); setPreview(null); setVideoUrl(""); setVideoFile(null);
    setRound((r) => r + 1);
  };
  const openTab = (key) => { reset(); setMessage(null); setTab(key); };
  const change = (e) => setForm({ ...form, [e.target.name]: e.target.value });

  const pickPhoto = (e) => {
    const f = e.target.files[0] || null;
    setFile(f);
    setPreview(f ? URL.createObjectURL(f) : null);
  };

  const pickVideo = (e) => {
    const f = e.target.files[0] || null;
    if (f && f.size > MAX_MB * 1024 * 1024) {
      setMessage({ bad: true, text: `That video is over ${MAX_MB} MB. Shorten it, or put it on YouTube and paste the link.` });
      e.target.value = "";
      setVideoFile(null);
      return;
    }
    setMessage(null);
    setVideoFile(f);
  };

  const uploadVideo = async () => {
    const ext = videoFile.name.split(".").pop().toLowerCase();
    const path = `${tab}/${Date.now()}.${ext}`;
    const bucket = supabase.storage.from("story-videos");
    const { error } = await bucket.upload(path, videoFile, { contentType: videoFile.type });
    if (error) throw new Error(`Video upload failed: ${error.message}`);
    return bucket.getPublicUrl(path).data.publicUrl;
  };

  const save = async () => {
    if (!form.name.trim() || !form.title.trim() || !form.story.trim()) {
      setMessage({ bad: true, text: "Enter the name, title and story first." });
      return;
    }
    if (videoUrl.trim() && !video && !videoFile) {
      setMessage({ bad: true, text: "That video link is not supported." });
      return;
    }
    setBusy(videoFile ? "Uploading video..." : "Saving...");
    setMessage(null);
    try {
      // upload first, so a failed upload leaves the form as it was
      const link = videoFile ? await uploadVideo() : videoUrl.trim();
      const fields = { file, name: form.name, title: form.title, story: form.story };
      let id = form.id;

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
        .update({ product: tab, video_url: link || null }).eq("id", id);
      if (error) throw new Error(`Story saved, but its page and video were not: ${error.message}`);

      reset();
      setMessage({ text: `Saved to the ${current.name} page.` });
    } catch (err) {
      setMessage({ bad: true, text: err.message });
    } finally {
      await fetchStories();
      setBusy("");
    }
  };

  const startEdit = (s) => {
    reset(); setMessage(null);
    setForm({ id: s.id, name: s.name || "", title: s.title || "", story: s.story || "" });
    setPreview(s.image_url);
    setVideoUrl(s.video_url || "");
  };

  const remove = async (id) => {
    if (!window.confirm("Delete this story permanently?")) return;
    try {
      await deleteStory(id);
      if (form.id === id) reset();
    } catch (err) {
      setMessage({ bad: true, text: `Not deleted: ${err.message}` });
    }
    fetchStories();
  };

  return (
    <div className="story-dashboard sd-page">
      <div className="dashboard-header">
        <div>
          <h2>Stories and videos</h2>
          <p>Each system has its own. <a href={current.path} target="_blank" rel="noreferrer">View the {current.name} page</a></p>
        </div>
        <span className={editing ? "badge edit" : "badge create"}>{editing ? "Editing" : "New"} {current.name} story</span>
      </div>

      <div className="sd-tabs" role="group" aria-label="Choose a system">
        {PRODUCTS.map((p) => (
          <button key={p.key} aria-pressed={tab === p.key} onClick={() => openTab(p.key)} disabled={!!busy}>
            {p.name} <span>{stories.filter((s) => productOf(s) === p.key).length}</span>
          </button>
        ))}
      </div>

      {message && <p role="status" className={`sd-msg ${message.bad ? "is-bad" : ""}`}>{message.text}</p>}

      <div className="sd-layout">
        <div className="form-card">
          <div className="form-grid">
            <label className="sd-field"><span>Person’s name</span>
              <input name="name" value={form.name} onChange={change} /></label>
            <label className="sd-field"><span>Story title</span>
              <input name="title" value={form.title} onChange={change} /></label>
            <label className="sd-field"><span>Story <em>{form.story.length} characters</em></span>
              <textarea name="story" value={form.story} onChange={change} /></label>
            <label className="sd-field"><span>Photo</span>
              <input key={`p${round}`} type="file" accept="image/*" onChange={pickPhoto} /></label>
            <label className="sd-field"><span>Upload a video <em>up to {MAX_MB} MB</em></span>
              <input key={`v${round}`} type="file" accept="video/mp4,video/webm,video/quicktime" onChange={pickVideo} /></label>
            <label className="sd-field"><span>Or paste a video link <em>YouTube, Vimeo, .mp4</em></span>
              <input type="url" value={videoUrl} disabled={!!videoFile} onChange={(e) => setVideoUrl(e.target.value)} /></label>
          </div>

          {preview && <div className="image-preview"><img src={preview} alt="Preview" /></div>}
          {video && !videoFile && (
            <div className="image-preview sd-video">
              {video.kind === "embed"
                ? <iframe src={video.src} title="Video preview" allowFullScreen />
                : <video src={video.src} controls preload="metadata" />}
            </div>
          )}

          <div className="btn-row">
            <button onClick={save} disabled={!!busy}>{busy || (editing ? "Update story" : `Publish to ${current.name}`)}</button>
            {editing && <button className="cancel" onClick={reset} disabled={!!busy}>Cancel</button>}
          </div>
        </div>

        <div className="stories-grid">
          {shown.length === 0 && <div className="empty">No {current.name} stories yet. Add the first one with the form.</div>}
          {shown.map((s) => (
            <div className={`story-card${form.id === s.id ? " is-editing" : ""}`} key={s.id}>
              <div className="sd-thumb">
                {s.image_url ? <img src={s.image_url} alt="" /> : <div className="sd-noimg">No photo</div>}
                {s.video_url && <span className="sd-vbadge">▶ Video</span>}
              </div>
              <div className="story-body">
                <h4>{s.name}</h4>
                <span className="title">{s.title}</span>
                <p>{s.story?.slice(0, 90)}{s.story?.length > 90 ? "..." : ""}</p>
              </div>
              <div className="story-actions">
                <button onClick={() => startEdit(s)} disabled={!!busy}>Edit</button>
                <button className="danger" onClick={() => remove(s.id)} disabled={!!busy}>Delete</button>
              </div>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
