// src/utils/storyVideo.js
//
// Turns a pasted video link into something a page can play. Supports YouTube (watch / youtu.be / shorts / embed),
// Vimeo, and a direct video file (.mp4 / .webm / .ogg / .mov). Anything else (or a non-https link) returns null,
// so a bad link can never break a page. Used by the Member Stories admin page and the Financial landing page.

export function parseVideo(input) {
  const raw = String(input || "").trim();
  if (!raw) return null;

  let u;
  try { u = new URL(raw); } catch { return null; }
  if (u.protocol !== "https:") return null;

  const host = u.hostname.replace(/^www\./, "").replace(/^m\./, "");

  // YouTube
  let id = null;
  if (host === "youtu.be") id = u.pathname.split("/")[1];
  else if (host === "youtube.com" || host === "youtube-nocookie.com") {
    if (u.pathname === "/watch") id = u.searchParams.get("v");
    else {
      const m = u.pathname.match(/^\/(embed|shorts|live|v)\/([^/?#]+)/);
      if (m) id = m[2];
    }
  }
  if (id && /^[\w-]{6,15}$/.test(id)) {
    return { kind: "embed", src: `https://www.youtube-nocookie.com/embed/${id}?rel=0`, label: "YouTube" };
  }

  // Vimeo
  if (host === "vimeo.com" || host === "player.vimeo.com") {
    const m = u.pathname.match(/(\d{6,12})/);
    if (m) return { kind: "embed", src: `https://player.vimeo.com/video/${m[1]}`, label: "Vimeo" };
  }

  // direct file
  if (/\.(mp4|webm|ogg|mov)$/i.test(u.pathname)) return { kind: "file", src: u.href, label: "Video" };

  return null;
}

// Plays a parsed video. (Plain function returning props so it needs no React import.)
export function isVideoLink(input) { return !!parseVideo(input); }
