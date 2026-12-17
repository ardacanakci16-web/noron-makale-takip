import { createBrowserClient } from "@supabase/ssr";
import type { SupabaseClient } from "@supabase/supabase-js";

let client: SupabaseClient | null = null;

export function sb(): SupabaseClient {
  if (!client) {
    client = createBrowserClient(
      process.env.NEXT_PUBLIC_SUPABASE_URL!,
      process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    );
  }
  return client;
}

export function errMsg(e: unknown): string {
  if (e && typeof e === "object" && "message" in e) return String((e as { message: unknown }).message);
  return "Beklenmeyen bir hata oluştu.";
}

/** Dosyayı storage'a yükler ve article_files tablosuna kaydeder. */
export async function uploadArticleFile(articleId: string, kind: string, file: File) {
  const ext = file.name.includes(".") ? file.name.split(".").pop()!.toLowerCase() : "bin";
  const path = `${articleId}/${kind}-${crypto.randomUUID()}.${ext}`;
  const { error: upErr } = await sb().storage.from("articles").upload(path, file, {
    contentType: file.type || undefined,
  });
  if (upErr) throw upErr;
  const { error } = await sb().rpc("add_file", {
    p_article: articleId,
    p_kind: kind,
    p_path: path,
    p_name: file.name,
  });
  if (error) throw error;
}

export async function openFile(path: string) {
  const { data, error } = await sb().storage.from("articles").createSignedUrl(path, 60 * 5);
  if (error) throw error;
  window.open(data.signedUrl, "_blank", "noopener");
}
