import React, { useEffect, useState } from "react";
import {
  createStory,
  updateStory,
  deleteStory,
} from "../../services/storyService";

import { supabase } from "../../supabaseClient";
import { parseVideo } from "../../utils/storyVideo";
import "./StoryDashboard.css";

export default function StoryDashboard() {
  const [stories, setStories] = useState([]);

  const [form, setForm] = useState({
    id: null,
    name: "",
    title: "",
    story: "",
  });

  // Optional video: a YouTube / Vimeo link, or a direct .mp4 link. Saved in member_stories.video_url.
  const [videoUrl, setVideoUrl] = useState("");
  const video = parseVideo(videoUrl);

  const [file, setFile] = useState(null);
  const [preview, setPreview] = useState(null);

  const [editMode, setEditMode] = useState(false);
  const [loading, setLoading] = useState(false);

  /* ================= FETCH ================= */
  const fetchStories = async () => {
    const { data, error } = await supabase
      .from("member_stories")
      .select("*")
      .order("created_at", { ascending: false });

    if (!error) setStories(data || []);
  };

  useEffect(() => {
    fetchStories();
  }, []);

  /* ================= INPUT ================= */
  const handleChange = (e) => {
    setForm({ ...form, [e.target.name]: e.target.value });
  };

  const handleFile = (e) => {
    const f = e.target.files[0];
    setFile(f);

    if (f) {
      setPreview(URL.createObjectURL(f));
    }
  };

  /* ================= RESET ================= */
  const reset = () => {
    setForm({ id: null, name: "", title: "", story: "" });
    setFile(null);
    setPreview(null);
    setVideoUrl("");
    setEditMode(false);
  };

  /* ================= VIDEO LINK =================
     The story itself (text + photo) is still saved by storyService, exactly as before. The video link is saved
     next to it with one small extra update, so storyService does not have to change. */
  const saveVideoLink = async (id, url) => {
    const { error } = await supabase
      .from("member_stories")
      .update({ video_url: url ? url.trim() : null })
      .eq("id", id);
    if (error) throw error;
  };

  /* ================= CREATE ================= */
  const handleCreate = async () => {
    try {
      setLoading(true);

      await createStory({
        file,
        name: form.name,
        title: form.title,
        story: form.story,
      });

      // attach the video link to the story that was just created (newest story with this name and title)
      if (videoUrl.trim()) {
        try {
          const { data: made } = await supabase
            .from("member_stories")
            .select("id")
            .eq("name", form.name)
            .eq("title", form.title)
            .order("created_at", { ascending: false })
            .limit(1);
          if (made && made[0]) await saveVideoLink(made[0].id, videoUrl);
        } catch (err) {
          alert("The story was saved, but its video link could not be. Make sure the video_url column exists (see the SQL note), then edit the story and save again.\n\n" + (err.message || ""));
        }
      }

      await fetchStories();
      reset();
    } catch (err) {
      alert("CREATE FAILED: " + err.message);
    } finally {
      setLoading(false);
    }
  };

  /* ================= EDIT ================= */
  const startEdit = (s) => {
    setForm({
      id: s.id,
      name: s.name,
      title: s.title,
      story: s.story,
    });

    setPreview(s.image_url);
    setVideoUrl(s.video_url || "");
    setEditMode(true);
  };

  /* ================= UPDATE ================= */
  const handleUpdate = async () => {
    try {
      setLoading(true);

      await updateStory({
        id: form.id,
        file,
        name: form.name,
        title: form.title,
        story: form.story,
        existingImage: stories.find((s) => s.id === form.id)?.image_url,
      });

      // save the video link when there is one, or when the story had one and it was cleared
      const had = stories.find((x) => x.id === form.id)?.video_url;
      if (videoUrl.trim() || had) {
        try {
          await saveVideoLink(form.id, videoUrl);
        } catch (err) {
          alert("The story was updated, but its video link could not be saved. Make sure the video_url column exists (see the SQL note).\n\n" + (err.message || ""));
        }
      }

      await fetchStories();
      reset();
    } catch (err) {
      alert("UPDATE FAILED: " + err.message);
    } finally {
      setLoading(false);
    }
  };

  /* ================= DELETE ================= */
  const handleDelete = async (id) => {
    if (!window.confirm("Delete this story permanently?")) return;

    await deleteStory(id);
    fetchStories();
  };

  return (
    <div className="story-dashboard sd-page">

      {/* ================= HEADER ================= */}
      <div className="dashboard-header">
        <div>
          <h2>Member stories</h2>
          <p>
            What you publish here appears on the Financial landing page
            {stories.length > 0 ? ` (${stories.length} ${stories.length === 1 ? "story" : "stories"} so far)` : ""}.
          </p>
        </div>

        <span className={editMode ? "badge edit" : "badge create"}>
          {editMode ? "Editing a story" : "New story"}
        </span>
      </div>

      <div className="sd-layout">

        {/* ================= FORM PANEL ================= */}
        <div className="form-card">

          <div className="form-grid">

            <label className="sd-field">
              <span>Member name</span>
              <input
                name="name"
                placeholder="e.g. Jane Wanjiku"
                value={form.name}
                onChange={handleChange}
              />
            </label>

            <label className="sd-field">
              <span>Story title</span>
              <input
                name="title"
                placeholder="e.g. From savings to a new shop"
                value={form.title}
                onChange={handleChange}
              />
            </label>

            <label className="sd-field sd-wide">
              <span>Story <em>{form.story.length} characters</em></span>
              <textarea
                name="story"
                placeholder="Member success story..."
                value={form.story}
                onChange={handleChange}
              />
            </label>

            <label className="sd-field sd-wide">
              <span>Photo</span>
              <input type="file" accept="image/*" onChange={handleFile} />
            </label>

            <label className="sd-field sd-wide">
              <span>Video link <em>optional</em></span>
              <input
                type="url"
                inputMode="url"
                placeholder="Paste a YouTube, Vimeo or .mp4 link"
                value={videoUrl}
                onChange={(e) => setVideoUrl(e.target.value)}
              />
              {videoUrl.trim() && !video && (
                <small className="sd-hint is-bad">That link is not supported. Use a https YouTube or Vimeo link, or a direct .mp4 link.</small>
              )}
              {video && <small className="sd-hint is-ok">✓ {video.label} video found. It will play on the Financial page.</small>}
            </label>

          </div>

          {preview && (
            <div className="image-preview">
              <img src={preview} alt="preview" />
            </div>
          )}

          {video && (
            <div className="image-preview sd-video">
              {video.kind === "embed" ? (
                <iframe src={video.src} title="Video preview" loading="lazy" allow="encrypted-media; picture-in-picture" allowFullScreen />
              ) : (
                <video src={video.src} controls preload="metadata" />
              )}
            </div>
          )}

          <div className="btn-row">

            {!editMode ? (
              <button onClick={handleCreate} disabled={loading}>
                {loading ? "Creating..." : "➕ Create Story"}
              </button>
            ) : (
              <>
                <button onClick={handleUpdate} disabled={loading}>
                  {loading ? "Updating..." : "💾 Update Story"}
                </button>

                <button className="cancel" onClick={reset}>
                  Cancel
                </button>
              </>
            )}

          </div>

        </div>

        {/* ================= STORIES GRID ================= */}
        <div className="stories-grid">

          {stories.length === 0 ? (
            <div className="empty">No stories yet. The first one you create will show here.</div>
          ) : (
            stories.map((s) => (
              <div className={`story-card${editMode && form.id === s.id ? " is-editing" : ""}`} key={s.id}>

                <div className="sd-thumb">
                  {s.image_url ? <img src={s.image_url} alt="" /> : <div className="sd-noimg">No photo</div>}
                  {s.video_url && <span className="sd-vbadge">▶ Video</span>}
                </div>

                <div className="story-body">
                  <h4>{s.name}</h4>
                  <span className="title">{s.title}</span>
                  <p>{s.story?.slice(0, 90)}...</p>
                </div>

                <div className="story-actions">

                  <button onClick={() => startEdit(s)}>
                    ✏️ Edit
                  </button>

                  <button
                    className="danger"
                    onClick={() => handleDelete(s.id)}
                  >
                    🗑 Delete
                  </button>

                </div>

              </div>
            ))
          )}

        </div>
      </div>

    </div>
  );
}
