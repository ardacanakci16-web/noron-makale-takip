"use client";

import { useEffect, useState } from "react";
import { Alert, Spinner } from "@/components/ui";
import { errMsg, sb } from "@/lib/supabase";

/** Dosya bağlantıları bu sayfayı yeni sekmede açar; sayfa imzalı adrese yönlendirir. */
export default function FilePage() {
  const [error, setError] = useState("");

  useEffect(() => {
    const path = new URLSearchParams(window.location.search).get("path");
    if (!path) {
      setError("Dosya bulunamadı.");
      return;
    }
    sb()
      .storage.from("articles")
      .createSignedUrl(path, 60 * 10)
      .then(({ data, error }) => {
        if (error || !data) throw error ?? new Error("Dosya açılamadı.");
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
