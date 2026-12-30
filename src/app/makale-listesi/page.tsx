"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { RecordManager, type FieldDef } from "@/components/RecordManager";
import { Alert, Button, Field, MultiFileInput, inputCls } from "@/components/ui";
import { PUB_STATUSES, QUARTILES, TONE_CLASSES } from "@/lib/constants";
import { errMsg, sb, uploadArticleFile } from "@/lib/supabase";
import type { Profile, Publication } from "@/lib/types";

function PubBadge({ status }: { status: string }) {
  const meta = PUB_STATUSES.find((s) => s.label === status);
  const tone = meta?.tone ?? "gray";
  return (
    <div className="flex flex-col items-start gap-1">
      <span className={`inline-flex rounded-full px-2.5 py-0.5 text-xs font-medium ring-1 ring-inset ${TONE_CLASSES[tone]}`}>
        {status}
      </span>
      {meta?.stage === "unapproved" && (
        <span
          title="Bu makale dergiye gönderilmek üzere tüm iç onaylardan henüz geçmedi."
          className="inline-flex items-center rounded-md bg-amber-50 px-1.5 py-0.5 text-[10px] font-semibold text-amber-800 ring-1 ring-inset ring-amber-200"
        >
          ⏳ Onaylar tamamlanmadı
        </span>
      )}
      {meta?.stage === "approved" && (
        <span
          title="Makale 1. Editör, 2. Editör ve 3 iç hakem onayından geçti."
          className="inline-flex items-center rounded-md bg-emerald-50 px-1.5 py-0.5 text-[10px] font-semibold text-emerald-700 ring-1 ring-inset ring-emerald-200"
        >
          ✓ İç onaylar tamamlandı
        </span>
      )}
    </div>
  );
}

const fmt = (d: string | null) => (d ? new Date(d + "T00:00:00").toLocaleDateString("tr-TR") : "—");

function normalizeTr(s: string | null | undefined) {
  return (s ?? "").trim().toLocaleLowerCase("tr").replace(/\s+/g, " ");
}

function guessAuthorId(authorName: string | null, profiles: Profile[]) {
  const target = normalizeTr(authorName);
  if (!target) return "";
  const exact = profiles.find((p) => normalizeTr(p.full_name) === target);
  if (exact) return exact.id;
  const partial = profiles.find((p) => {
    const fn = normalizeTr(p.full_name);
    return fn && (fn.includes(target) || target.includes(fn));
  });
  return partial?.id ?? "";
}

const FIELDS: FieldDef<Publication>[] = [
  {
    key: "title",
    label: "Makale",
    required: true,
    width: "w-[22%]",
    cellClass: "font-medium text-slate-900",
    render: (r) =>
      r.article_id ? (
        <Link href={`/articles/${r.article_id}`} className="hover:text-indigo-700 hover:underline">
          {r.title}
        </Link>
      ) : (
        r.title
      ),
  },
  { key: "sent_date", label: "Tarih", type: "date", width: "w-[8%]", render: (r) => fmt(r.sent_date) },
  { key: "journal", label: "Dergi", width: "w-[11.5%]" },
  { key: "author_name", label: "Sorumlu Yazar", width: "w-[9.5%]" },
  {
    key: "status",
    label: "Durum",
    width: "w-[12%]",
    type: "select",
    required: true,
    options: PUB_STATUSES.map((s) => s.label),
    render: (r) => <PubBadge status={r.status} />,
  },
  { key: "note", label: "Açıklama", width: "w-[12.5%]" },
  { key: "quartile", label: "Q", suggestions: QUARTILES, width: "w-[4.5%]" },
  { key: "indexes", label: "İndeks", placeholder: "SCIE, Scopus", width: "w-[8%]" },
];

export default function PublicationsPage() {
  const { isEditor, has } = useAuth();
  const isPrimary = has("primary_editor");
  const [profiles, setProfiles] = useState<Profile[]>([]);
  const [revTarget, setRevTarget] = useState<Publication | null>(null);
  const [authorId, setAuthorId] = useState("");
  const [revType, setRevType] = useState<"" | "minor" | "major">("");
  const [templates, setTemplates] = useState<File[]>([]);
  const [files, setFiles] = useState<File[]>([]);
  const [deadline, setDeadline] = useState("");
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [formErr, setFormErr] = useState("");
  const [doneBanner, setDoneBanner] = useState<{ title: string; articleId: string } | null>(null);
  const [reloadKey, setReloadKey] = useState(0);

  useEffect(() => {
    if (!isPrimary) return;
    (async () => {
      const { data } = await sb().from("profiles").select("id,email,full_name").order("full_name");
      setProfiles((data as Profile[]) ?? []);
    })();
  }, [isPrimary]);

  useEffect(() => {
    if (!revTarget) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !busy) setRevTarget(null);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [revTarget, busy]);

  function openRevisionModal(pub: Publication) {
    setFormErr("");
    setDoneBanner(null);
    setRevTarget(pub);
    setAuthorId(guessAuthorId(pub.author_name, profiles));
    setRevType("");
    setTemplates([]);
    setFiles([]);
    setDeadline("");
    setNote("");
  }

  async function submitRevision() {
    if (!revTarget) return;
    setFormErr("");
    if (!revTarget.article_id && !authorId) {
      setFormErr("Lütfen sistemde kayıtlı sorumlu yazarı seçin.");
      return;
    }
    setBusy(true);
    try {
      const { data: articleId, error } = await sb().rpc("open_publication_revision", {
        p_publication: revTarget.id,
        p_author_id: revTarget.article_id ? null : authorId,
        p_note: note || null,
        p_deadline: deadline ? new Date(deadline).toISOString() : null,
        p_revision_type: revType || null,
      });
      if (error) throw error;
      const aid = String(articleId);
      for (const f of templates) await uploadArticleFile(aid, "journal_template", f);
      for (const f of files) await uploadArticleFile(aid, "journal_file", f);
      setDoneBanner({ title: revTarget.title, articleId: aid });
      setRevTarget(null);
      setReloadKey((k) => k + 1);
      window.dispatchEvent(new Event("noron:refresh"));
    } catch (e) {
      setFormErr(errMsg(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-slate-900">Makale Listesi</h1>
        <p className="mt-1 text-sm text-slate-500">
          Sisteme girilen tüm makaleler burada otomatik görünür. Dergiye gönderim için tüm iç onaylardan henüz geçmemiş
          makaleler onay aşaması ve <strong>Onaylar tamamlanmadı</strong> etiketiyle işaretlenir.
          {isPrimary
            ? " Birincil Editör olarak kayıtları düzenleyebilir ve sonradan eklenen makaleleri de sorumlu yazara dergi revizyonuna açabilirsiniz."
            : isEditor
              ? " Editör olarak kayıtları ekleyip düzenleyebilirsiniz."
              : ""}
        </p>
      </div>

      {doneBanner && (
        <Alert kind="success">
          <strong>{doneBanner.title}</strong> sorumlu yazara dergi revizyonu için düzenlemeye açıldı.{" "}
          <Link href={`/articles/${doneBanner.articleId}`} className="font-semibold underline">
            Makale sayfasına git →
          </Link>
        </Alert>
      )}

      {isPrimary && revTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-3 backdrop-blur-[1px] sm:p-4"
          onClick={(e) => {
            if (e.target === e.currentTarget && !busy) setRevTarget(null);
          }}
        >
          <div className="flex max-h-[90vh] w-full max-w-2xl flex-col overflow-hidden rounded-2xl border border-slate-200 bg-surface shadow-2xl">
            <header className="flex shrink-0 items-center justify-between gap-3 border-b border-slate-100 px-5 py-3.5">
              <h2 className="min-w-0 truncate text-sm font-semibold text-slate-900">
                Dergi Revizyonu Aç (Sorumlu Yazara İlet)
              </h2>
              <button
                type="button"
                disabled={busy}
                onClick={() => setRevTarget(null)}
                aria-label="Kapat"
                className="grid h-7 w-7 shrink-0 place-items-center rounded-lg text-slate-500 hover:bg-slate-100"
              >
                ✕
              </button>
            </header>

            <div className="min-w-0 flex-1 space-y-4 overflow-y-auto p-4 sm:p-5">
              <div className="rounded-lg bg-slate-50 p-3 text-sm">
                <div className="font-medium text-slate-900 [overflow-wrap:anywhere]">{revTarget.title}</div>
                <div className="mt-1 text-xs text-slate-500">
                  Dergi: {revTarget.journal || "—"} · Listedeki Sorumlu Yazar: {revTarget.author_name || "—"}
                </div>
              </div>

              {!revTarget.article_id && (
                <Field
                  label="Sisteme kayıtlı sorumlu yazar *"
                  hint="Bu makale sisteme sonradan eklendiği için revizyon erişimi verilecek yazar hesabını seçin. Yazar listede yoksa önce .edu.tr e-postasıyla kayıt olmalıdır."
                >
                  <select className={inputCls} value={authorId} onChange={(e) => setAuthorId(e.target.value)}>
                    <option value="">Sorumlu yazar seçin…</option>
                    {profiles.map((p) => (
                      <option key={p.id} value={p.id}>
                        {p.full_name ? `${p.full_name} (${p.email})` : p.email}
                      </option>
                    ))}
                  </select>
                </Field>
              )}

              <div className="grid gap-4 sm:grid-cols-2">
                <div className="min-w-0">
                  <Field label="Revizyon türü" asDiv>
                    <div className="grid grid-cols-3 gap-1.5 rounded-lg bg-slate-100 p-1">
                      {(
                        [
                          { value: "", label: "Genel" },
                          { value: "minor", label: "Minor" },
                          { value: "major", label: "Major" },
                        ] as const
                      ).map((opt) => (
                        <button
                          key={opt.value}
                          type="button"
                          onClick={() => setRevType(opt.value)}
                          className={`rounded-md py-1.5 text-xs font-medium ${
                            revType === opt.value ? "bg-surface text-slate-900 shadow-sm" : "text-slate-600"
                          }`}
                        >
                          {opt.label}
                        </button>
                      ))}
                    </div>
                  </Field>
                </div>
                <div className="min-w-0">
                  <Field label="Revizyon son tarihi (isteğe bağlı)">
                    <input type="datetime-local" className={inputCls} value={deadline} onChange={(e) => setDeadline(e.target.value)} />
                  </Field>
                </div>
                <div className="min-w-0">
                  <Field
                    label="Dergi şablonu (isteğe bağlı)"
                    hint="Yazara gönderilecek dergi şablonu, yanıt mektubu şablonu vb."
                    asDiv
                  >
                    <MultiFileInput files={templates} setFiles={setTemplates} />
                  </Field>
                </div>
                <div className="min-w-0">
                  <Field label="Dergi hakem / revizyon dosyaları (isteğe bağlı)" asDiv>
                    <MultiFileInput files={files} setFiles={setFiles} />
                  </Field>
                </div>
              </div>

              <Field label="Dergi revizyonu notu / istenen değişiklikler">
                <textarea
                  className={`${inputCls} min-h-20`}
                  placeholder="Derginin istediği düzeltmeleri veya hakem yorumlarını yazın..."
                  value={note}
                  onChange={(e) => setNote(e.target.value)}
                />
              </Field>

              {formErr && <Alert>{formErr}</Alert>}
            </div>

            <footer className="flex shrink-0 flex-wrap items-center justify-end gap-2 border-t border-slate-100 bg-slate-50/70 px-5 py-3">
              <Button variant="ghost" disabled={busy} onClick={() => setRevTarget(null)}>
                Vazgeç
              </Button>
              <Button busy={busy} onClick={submitRevision}>
                Sorumlu yazara düzenlemeye aç
              </Button>
            </footer>
          </div>
        </div>
      )}

      <RecordManager<Publication>
        table="publications"
        fields={FIELDS}
        canEdit={isEditor}
        orderBy="sent_date"
        ascending={false}
        nullsFirst
        itemLabel="Makale"
        searchKeys={["title", "journal", "author_name", "indexes"]}
        filter={{ key: "status", label: "Durum", options: PUB_STATUSES.map((s) => s.label) }}
        reloadKey={reloadKey}
        extraActions={
          isPrimary
            ? (r) =>
                r.article_id ? (
                  <Link href={`/articles/${r.article_id}`} className="text-emerald-700 hover:underline">
                    Makaleye git
                  </Link>
                ) : r.status !== "Kabul" ? (
                  <button className="text-amber-700 font-medium hover:underline" onClick={() => openRevisionModal(r)}>
                    Revizyona aç
                  </button>
                ) : null
            : undefined
        }
      />
    </div>
  );
}
