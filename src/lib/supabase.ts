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
export async function uploadArticleFile(articleId: string, kind: string, file: File, displayName?: string) {
  const rawExt = file.name.includes(".") ? file.name.split(".").pop()!.toLowerCase() : "";
  const ext = rawExt.replace(/[^a-z0-9]/g, "") || "bin";
  const path = `${articleId}/${kind}-${crypto.randomUUID()}.${ext}`;
  const { error: upErr } = await sb().storage.from("articles").upload(path, file, {
    contentType: file.type || undefined,
  });
  if (upErr) throw upErr;
  const rawName = (displayName || file.name).trim();
  const safeName = rawName.length <= 255 ? rawName : `${rawName.slice(0, 240)}...${ext}`;
  const { error } = await sb().rpc("add_file", {
    p_article: articleId,
    p_kind: kind,
    p_path: path,
    p_name: safeName,
  });
  if (error) throw error;
}

/** Yazarın yüklediği dosyayı geri çeker ve Storage'dan temizler */
export async function withdrawAuthorFile(fileId: string) {
  const { data: oldPath, error } = await sb().rpc("delete_author_file", { p_file_id: fileId });
  if (error) throw error;
  if (oldPath) {
    await sb().storage.from("articles").remove([String(oldPath)]).catch(() => {});
  }
}

/** Yazarın yüklediği dosyayı yenisiyle atomik olarak değiştirir ve eski dosyayı temizler */
export async function replaceAuthorFile(
  articleId: string,
  oldFileId: string,
  kind: "manuscript" | "response",
  newFile: File,
  displayName?: string,
) {
  const rawExt = newFile.name.includes(".") ? newFile.name.split(".").pop()!.toLowerCase() : "";
  const ext = rawExt.replace(/[^a-z0-9]/g, "") || "bin";
  const newPath = `${articleId}/${kind}-${crypto.randomUUID()}.${ext}`;
  const { error: upErr } = await sb().storage.from("articles").upload(newPath, newFile, {
    contentType: newFile.type || undefined,
  });
  if (upErr) throw upErr;

  const rawName = (displayName || newFile.name).trim();
  const safeName = rawName.length <= 255 ? rawName : `${rawName.slice(0, 240)}...${ext}`;
  const { data: oldPath, error } = await sb().rpc("replace_author_file", {
    p_old_file_id: oldFileId,
    p_new_path: newPath,
    p_new_name: safeName,
  });
  if (error) {
    // RPC başarısız olduysa yeni yüklenen sahipsiz dosyayı temizle
    await sb().storage.from("articles").remove([newPath]).catch(() => {});
    throw error;
  }
  if (oldPath) {
    await sb().storage.from("articles").remove([String(oldPath)]).catch(() => {});
  }
}

/** Storage'daki makale klasörünü tamamen siler (Birincil Editör) */
export async function removeArticleFolder(articleId: string) {
  const { data, error } = await sb().storage.from("articles").list(articleId, { limit: 1000 });
  if (error) throw error;
  const paths = (data ?? []).map((f) => `${articleId}/${f.name}`);
  if (paths.length) {
    const { error: e2 } = await sb().storage.from("articles").remove(paths);
    if (e2) throw e2;
  }
}
