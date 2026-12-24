"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { RecordManager, type FieldDef } from "@/components/RecordManager";
import { Alert, Button, Card, Field, inputCls } from "@/components/ui";
import { PUB_STATUSES, QUARTILES, TONE_CLASSES } from "@/lib/constants";
import { errMsg, sb, uploadArticleFile } from "@/lib/supabase";
import type { Profile, Publication } from "@/lib/types";

function PubBadge({ status }: { status: string }) {
  const tone = PUB_STATUSES.find((s) => s.label === status)?.tone ?? "gray";
  return (
    <span className={`inline-flex rounded-full px-2.5 py-0.5 text-xs font-medium ring-1 ring-inset ${TONE_CLASSES[tone]}`}>
      {status}
    </span>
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
    width: "w-[25%]",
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
  { key: "sent_date", label: "Tarih", type: "date", width: "w-[8.5%]", render: (r) => fmt(r.sent_date) },
  { key: "journal", label: "Dergi", width: "w-[12%]" },
  { key: "author_name", label: "Sorumlu Yazar", width: "w-[9.5%]" },
  {
    key: "status",
    label: "Durum",
    width: "w-[12.5%]",
    type: "select",
    required: true,
    options: PUB_STATUSES.map((s) => s.label),
    render: (r) => <PubBadge status={r.status} />,
  },
  { key: "note", label: "Açıklama", width: "w-[13%]" },
  { key: "quartile", label: "Q", suggestions: QUARTILES, width: "w-[4.5%]" },
  { key: "indexes", label: "İndeks", placeholder: "SCIE, Scopus", width: "w-[8%]" },
];

function MultiFilePicker({ files, setFiles }: { files: File[]; setFiles: (f: File[]) => void }) {
  return (
    <div className="space-y-2">
      <label className="inline-block cursor-pointer rounded-lg bg-surface px-3 py-2 text-sm font-medium text-slate-700 ring-1 ring-inset ring-slate-300 hover:bg-slate-50">
        Dosya ekle
        <input
          type="file"
          multiple
          className="hidden"
          onChange={(e) => {
            setFiles([...files, ...Array.from(e.target.files ?? [])]);
            e.target.value = "";
          }}
        />
      </label>
      {files.length > 0 && (
        <ul className="space-y-1 text-sm text-slate-600">
          {files.map((f, i) => (
            <li key={i} className="flex items-center justify-between gap-2">
              <span className="truncate">{f.name}</span>
              <button type="button" className="text-xs text-rose-700 hover:underline" onClick={() => setFiles(files.filter((_, j) => j !== i))}>
                kaldır
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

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
    window.scrollTo({ top: 0, behavior: "smooth" });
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
          Dergiye gönderilen makaleler. Sistemdeki bir makale submitlendiğinde listeye otomatik eklenir ve dergi süreci
          ilerledikçe durumu güncellenir.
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
        <Card title="Makale Listesinden Dergi Revizyonu Aç (Sorumlu Yazara İlet)">
          <div className="space-y-4">
            <div className="rounded-lg bg-slate-50 p-3 text-sm">
              <div className="font-medium text-slate-900">{revTarget.title}</div>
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
              <Field label="Revizyon türü">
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
              <Field label="Revizyon son tarihi (isteğe bağlı)">
                <input type="datetime-local" className={inputCls} value={deadline} onChange={(e) => setDeadline(e.target.value)} />
              </Field>
              <Field label="Dergi şablonu (isteğe bağlı)" hint="Yazara gönderilecek dergi şablonu, yanıt mektubu şablonu vb.">
                <MultiFilePicker files={templates} setFiles={setTemplates} />
              </Field>
              <Field label="Dergi hakem / revizyon dosyaları (isteğe bağlı)">
                <MultiFilePicker files={files} setFiles={setFiles} />
              </Field>
            </div>

            <Field label="Dergi revizyonu notu / istenen değişiklikler">
              <textarea
                className={`${inputCls} min-h-24`}
                placeholder="Derginin istediği düzeltmeleri veya hakem yorumlarını yazın..."
                value={note}
                onChange={(e) => setNote(e.target.value)}
              />
            </Field>

            {formErr && <Alert>{formErr}</Alert>}

            <div className="flex flex-wrap gap-3">
              <Button busy={busy} onClick={submitRevision}>
                Sorumlu yazara düzenlemeye aç
              </Button>
              <Button variant="ghost" onClick={() => setRevTarget(null)}>
                Vazgeç
              </Button>
            </div>
          </div>
        </Card>
      )}

      <RecordManager<Publication>
        table="publications"
        fields={FIELDS}
        canEdit={isEditor}
        orderBy="sent_date"
        ascending={false}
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
