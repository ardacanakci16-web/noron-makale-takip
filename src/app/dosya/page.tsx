"use client";

import { useEffect, useState } from "react";
import { Alert, Spinner } from "@/components/ui";
import { errMsg, sb } from "@/lib/supabase";

const SAFE_PATH = /^[0-9a-f-]{36}\/[a-z0-9_.-]+$/i;

/** Dosya bağlantıları bu sayfayı yeni sekmede açar; sayfa imzalı adrese yönlendirir. */
export default function FilePage() {
  const [error, setError] = useState("");

  useEffect(() => {
    const path = new URLSearchParams(window.location.search).get("path");
    if (!path || !SAFE_PATH.test(path) || path.includes("..")) {
      setError("Geçersiz dosya yolu.");
      return;
    }
    sb()
      .storage.from("articles")
      .createSignedUrl(path, 60 * 10)
      .then(({ data, error }) => {
        if (error || !data?.signedUrl || !data.signedUrl.startsWith("https://")) {
          throw error ?? new Error("Dosya açılamadı.");
        }
        window.location.replace(data.signedUrl);
      })
      .catch((e) => setError(`Dosya açılamadı: ${errMsg(e)}`));
  }, []);

  return (
    <div className="mx-auto max-w-md py-16 text-center">
      {error ? <Alert>{error}</Alert> : <Spinner />}
    </div>
  );
}
