"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { Alert, Button, Card, Field, FileInput, inputCls } from "@/components/ui";
import { errMsg, sb, uploadArticleFile } from "@/lib/supabase";
import type { Profile } from "@/lib/types";

type AuthorSlot = { key: number; mode: "user" | "external"; user_id: string; name: string };

let slotKey = 0;
const newSlot = (mode: AuthorSlot["mode"] = "user", user_id = ""): AuthorSlot => ({ key: ++slotKey, mode, user_id, name: "" });

export default function NewArticlePage() {
  const { user, profile } = useAuth();
  const router = useRouter();
  const [people, setPeople] = useState<Profile[]>([]);
  const [title, setTitle] = useState("");
  const [abstract, setAbstract] = useState("");
  const [authors, setAuthors] = useState<AuthorSlot[]>(() => [newSlot()]);
  const [pdf, setPdf] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    sb()
      .from("profiles")
      .select("id,email,full_name")
      .order("full_name")
      .then(({ data }) => setPeople(data ?? []));
  }, []);

  useEffect(() => {
    if (user) setAuthors((a) => (a.length === 1 && !a[0].user_id && a[0].mode === "user" ? [{ ...a[0], user_id: user.id }] : a));
  }, [user]);

  function setSlot(i: number, patch: Partial<AuthorSlot>) {
    setAuthors((a) => a.map((s, j) => (j === i ? { ...s, ...patch } : s)));
  }
  function move(i: number, d: -1 | 1) {
    setAuthors((a) => {
      const j = i + d;
      if (j < 0 || j >= a.length) return a;
      const b = [...a];
      [b[i], b[j]] = [b[j], b[i]];
      return b;
    });
  }
  const remove = (i: number) => setAuthors((a) => (a.length > 1 ? a.filter((_, j) => j !== i) : a));
  const add = () => setAuthors((a) => [...a, newSlot()]);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    if (!pdf) return setError("Derlenmiş PDF dosyasını yükleyin.");
    if (pdf.type !== "application/pdf" && !pdf.name.toLowerCase().endsWith(".pdf")) return setError("Yalnızca PDF yüklenebilir.");

    const list: { position: number; user_id: string | null; name: string }[] = [];
    for (let i = 0; i < authors.length; i++) {
      const s = authors[i];
      if (s.mode === "user") {
        const p = people.find((x) => x.id === s.user_id);
        if (!p) return setError(`${i + 1}. yazar için bir kişi seçin.`);
        list.push({ position: i + 1, user_id: p.id, name: p.full_name || p.email });
      } else {
        if (!s.name.trim()) return setError(`${i + 1}. yazarın adını girin.`);
        list.push({ position: i + 1, user_id: null, name: s.name.trim() });
      }
    }
    if (list.length === 0) return setError("En az bir yazar ekleyin.");
    const ids = list.map((a) => a.user_id).filter(Boolean);
    if (new Set(ids).size !== ids.length) return setError("Aynı kişi birden fazla yazar sırasına eklenemez.");

    setBusy(true);
    let articleId: string | null = null;
    try {
      const { data, error } = await sb().rpc("create_article", {
        p_title: title,
        p_abstract: abstract,
        p_authors: list,
      });
      if (error) throw error;
      articleId = data as string;
      await uploadArticleFile(articleId, "manuscript", pdf);
      const { error: e2 } = await sb().rpc("author_submit", { p_article: articleId, p_note: null });
      if (e2) throw e2;
      router.push(`/articles/${articleId}`);
    } catch (e) {
      setBusy(false);
      if (articleId) {
        setError(`Makale taslak olarak oluşturuldu ancak gönderim tamamlanamadı: ${errMsg(e)}. Makale sayfasından tekrar deneyebilirsiniz.`);
        setTimeout(() => router.push(`/articles/${articleId}`), 2500);
      } else setError(errMsg(e));
    }
  }

  return (
    <div className="mx-auto max-w-3xl space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-slate-900">Yeni makale ekle</h1>
        <p className="mt-1 text-sm text-slate-500">
          Gönderdiğiniz makale önce Birincil Editörün, ardından İkincil Editörün onayına gider.
        </p>
      </div>

      <form onSubmit={submit} className="space-y-6">
        <Card title="Makale bilgileri">
          <div className="space-y-4">
            <Field label="Başlık">
              <input className={inputCls} value={title} onChange={(e) => setTitle(e.target.value)} required />
            </Field>
            <Field label="Abstract">
              <textarea className={`${inputCls} min-h-40`} value={abstract} onChange={(e) => setAbstract(e.target.value)} required />
            </Field>
          </div>
        </Card>

        <Card title="Yazar sıralaması">
          <div className="space-y-4">
            {authors.map((s, i) => (
              <div key={s.key} className="grid gap-3 sm:grid-cols-[80px_170px_1fr_auto] sm:items-center">
                <span className="text-sm font-medium text-slate-700">{i + 1}. yazar</span>
                <select
                  className={inputCls}
                  value={s.mode}
                  onChange={(e) => setSlot(i, { mode: e.target.value as AuthorSlot["mode"] })}
                >
                  <option value="user">Sistemde kayıtlı</option>
                  <option value="external">Kayıtlı değil</option>
                </select>
                {s.mode === "user" ? (
                  <select className={inputCls} value={s.user_id} onChange={(e) => setSlot(i, { user_id: e.target.value })}>
                    <option value="">Kişi seçin…</option>
                    {people.map((p) => (
                      <option key={p.id} value={p.id}>
                        {p.full_name || p.email} {p.id === profile?.id ? "(siz)" : ""}
                      </option>
                    ))}
                  </select>
                ) : (
                  <input
                    className={inputCls}
                    placeholder="Ad Soyad"
                    value={s.name}
                    onChange={(e) => setSlot(i, { name: e.target.value })}
                  />
                )}
                <div className="flex gap-1">
                  <IconBtn label="Yukarı taşı" disabled={i === 0} onClick={() => move(i, -1)}>↑</IconBtn>
                  <IconBtn label="Aşağı taşı" disabled={i === authors.length - 1} onClick={() => move(i, 1)}>↓</IconBtn>
                  <IconBtn label="Yazarı çıkar" disabled={authors.length === 1} onClick={() => remove(i)} danger>✕</IconBtn>
                </div>
              </div>
            ))}
            <Button type="button" variant="secondary" onClick={add}>
              + Yazar ekle
            </Button>
            <p className="text-xs text-slate-500">
              Sistemde kayıtlı yazarlar makaleyi kendi ana ekranlarında görür ve bildirim alır.
            </p>
          </div>
        </Card>

        <Card title="Derlenmiş PDF">
          <FileInput file={pdf} onChange={setPdf} accept="application/pdf,.pdf" />
          <p className="mt-2 text-xs text-slate-500">En fazla 50 MB.</p>
        </Card>

        {error && <Alert>{error}</Alert>}
        <div className="flex justify-end gap-3">
          <Button type="button" variant="secondary" onClick={() => router.back()}>
            Vazgeç
          </Button>
          <Button type="submit" busy={busy}>
            Gönder
          </Button>
        </div>
      </form>
    </div>
  );
}

function IconBtn({ label, onClick, disabled, danger, children }: { label: string; onClick: () => void; disabled?: boolean; danger?: boolean; children: React.ReactNode }) {
  return (
    <button
      type="button"
      title={label}
      aria-label={label}
      onClick={onClick}
      disabled={disabled}
      className={`grid h-9 w-9 place-items-center rounded-lg text-sm ring-1 ring-inset ring-slate-300 disabled:opacity-30 ${
        danger ? "text-rose-600 hover:bg-rose-50" : "text-slate-600 hover:bg-slate-100"
      }`}
    >
      {children}
    </button>
  );
}
