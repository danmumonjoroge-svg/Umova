// src/Public/sitePhotos.js
// Photos uploaded on the Site Photos page. Any slot without one keeps the built-in picture.
import { useEffect, useState } from "react";
import { supabase } from "../supabaseClient";

export function useSitePhotos() {
  const [photos, setPhotos] = useState({});
  useEffect(() => {
    let live = true;
    supabase
      .from("site_photos")
      .select("slot, url")
      .then(({ data, error }) => {
        if (live && !error && data) setPhotos(Object.fromEntries(data.map((r) => [r.slot, r.url])));
      })
      .catch(() => {});
    return () => { live = false; };
  }, []);
  return photos;
}
