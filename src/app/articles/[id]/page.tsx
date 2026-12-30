"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import { useCallback, useEffect, useMemo, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { Alert, Button, Card, LinkifiedText, Spinner, StatusBadge, useNow } from "@/components/ui";
import { ActionPanel } from "@/components/ActionPanel";
import { CHECKLIST, FILE_KIND_LABELS, STATUS_INFO, UPLOAD_CHECKLIST, fmtDate, remaining, safeHttpUrl } from "@/lib/constants";
import { errMsg, replaceAuthorFile, sb, withdrawAuthorFile } from "@/lib/supabase";
import type { ArticleData, ArticleFile, Assignment, Profile, Status, SubmissionChecklistRecord, UploadChecklistRecord } from "@/lib/types";

const AUTHOR_EDITABLE_STATUSES: Status[] = ["draft", "editor1_review", "editor_revision", "reviewer_revision", "rework", "journal_revision"];

function parseFileTag(fileName: string) {
  const m = fileName.match(/^\[([^\]]+)\]\s+(.+)$/);
  return { tag: m?.[1] ?? null, displayName: m?.[2] ?? fileName };
}

function dateKeyTr(iso: string) {
  const d = new Date(iso);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function fmtDateDay(key: string) {
  const [y, m, d] = key.split("-");
  return `${d}.${m}.${y}`;
}

/**
 * Dosyaları (en yeni → en eski sıralı) güncel ve arşiv olarak ayırır:
 * - Makale PDF'inde yalnızca en güncel sürüm güncel alanda kalır; eskiler arşive gider.
 * - Etiketli yazar dosyalarında ([Yanıt Mektubu], [Kapak Mektubu] vb.) her etiketin son yükleme oturumu günceldir.
 * - Diğer türlerde (editör/dergi/şablon/hakem) aynı türün son yükleme oturumu (2 dk pencere) günceldir; önceki tarihler arşive gider.
 */
function splitCurrentAndArchive(list: ArticleFile[]) {
  const latestByGroup = new Map<string, number>();
  const current: ArticleFile[] = [];
  const archived: ArticleFile[] = [];
  const BATCH_MS = 2 * 60 * 1000;

  for (const f of list) {
    const { tag } = parseFileTag(f.file_name);
    const groupKey =
      f.kind === "manuscript"
        ? "manuscript"
        : f.kind === "response" && tag
          ? `response:tag:${tag.toLocaleLowerCase("tr")}`
          : f.kind === "reviewer_file"
            ? `reviewer:${f.uploaded_by}`
            : f.kind;

    const ts = new Date(f.created_at).getTime();
    const firstTs = latestByGroup.get(groupKey);
    if (firstTs === undefined) {
      latestByGroup.set(groupKey, ts);
      current.push(f);
    } else if (f.kind !== "manuscript" && Math.abs(firstTs - ts) <= BATCH_MS) {
      current.push(f);
    } else {
      archived.push(f);
    }
  }
  return { current, archived };
}

export default function ArticlePage() {
  const { id } = useParams<{ id: string }>();
  const { user, isEditor } = useAuth();
  const [data, setData] = useState<ArticleData | null>(null);
  const [upChecks, setUpChecks] = useState<UploadChecklistRecord[]>([]);
  const [subChecks, setSubChecks] = useState<SubmissionChecklistRecord[]>([]);
  const [fileBusy, setFileBusy] = useState<string | null>(null);
  const [fileErr, setFileErr] = useState("");
  const [fileOk, setFileOk] = useState("");
  const [archiveOpen, setArchiveOpen] = useState(false);
  const [archiveDate, setArchiveDate] = useState("");
  const [notFound, setNotFound] = useState(false);
  const now = useNow();

  const load = useCallback(async () => {
    await sb().rpc("check_deadlines");
    const [a, au, f, ev, revRpc, pp, uc, sc] = await Promise.all([
      sb().from("articles").select("*").eq("id", id).maybeSingle(),
      sb().from("article_authors").select("*").eq("article_id", id).order("position"),
      sb().from("article_files").select("*").eq("article_id", id).order("created_at", { ascending: false }),
      sb().from("article_events").select("*").eq("article_id", id).order("created_at", { ascending: false }),
      sb().rpc("get_article_reviews", { p_article: id }),
      sb().from("profiles").select("id,email,full_name"),
      sb().from("upload_checklists").select("*").eq("article_id", id).order("created_at", { ascending: false }),
      sb().from("submission_checklists").select("*").eq("article_id", id).order("created_at", { ascending: false }),
    ]);
    if (!a.data) {
      setNotFound(true);
      return;
    }

    // 008 migration henüz uygulanmadıysa eski sorguya düş
    let assignments: Assignment[] = [];
    if (!revRpc.error && Array.isArray(revRpc.data)) {
      assignments = (revRpc.data as Assignment[]).map((r) => ({ ...r, article_id: id }));
    } else {
      const legacy = await sb().from("reviewer_assignments").select("*").eq("article_id", id).order("assigned_at");
      assignments = (legacy.data as Assignment[]) ?? [];
    }

    setData({
      article: a.data,
      authors: au.data ?? [],
      files: f.data ?? [],
      events: ev.data ?? [],
      assignments,
      people: new Map((pp.data ?? []).map((p: Profile) => [p.id, p])),
    });
    setUpChecks((uc.data as UploadChecklistRecord[]) ?? []);
    setSubChecks((sc.data as SubmissionChecklistRecord[]) ?? []);
  }, [id]);

  useEffect(() => {
    load();
  }, [load]);

  const reload = useCallback(async () => {
    await load();
    window.dispatchEvent(new Event("noron:refresh"));
  }, [load]);

  const isAuthor = useMemo(
    () => !!data && (data.article.owner_id === user?.id || data.authors.some((x) => x.user_id === user?.id)),
    [data, user],
  );

  if (notFound)
    return (
      <Alert>
        Makale bulunamadı veya görüntüleme yetkiniz yok. <Link href="/" className="underline">Ana sayfaya dön</Link>
      </Alert>
    );
  if (!data) return <Spinner />;

  const { article, authors, files, events, assignments, people } = data;
  const name = (uid: string | null) => (uid ? people.get(uid)?.full_name || people.get(uid)?.email || "—" : "Sistem");
  const journalHref = safeHttpUrl(article.journal_url);

  const deadline =
    article.status === "under_review"
      ? { label: "Hakem değerlendirme süresi", at: article.review_deadline }
      : article.status === "submit_window"
        ? { label: "Submit izni bitişi", at: article.submit_deadline }
        : article.status === "journal_revision"
          ? { label: "Dergi revizyon son tarihi", at: article.journal_deadline }
          : null;
  const rem = deadline ? remaining(deadline.at, now) : null;

  const showReviewerNames = isEditor;
  const isReviewerOnly = !isEditor && !isAuthor;
  const canAuthorManageFiles = isAuthor && AUTHOR_EDITABLE_STATUSES.includes(article.status);

  const visibleFiles = files.filter((f) => !(isReviewerOnly && f.kind === "reviewer_file" && f.uploaded_by !== user?.id));
  const { current: currentFiles, archived: archivedFiles } = splitCurrentAndArchive(visibleFiles);
  const archiveDates = Array.from(
    archivedFiles.reduce((acc, f) => {
      const k = dateKeyTr(f.created_at);
      acc.set(k, (acc.get(k) ?? 0) + 1);
      return acc;
    }, new Map<string, number>()),
  );
  const shownArchived = archiveDate
    ? archivedFiles.filter((f) => dateKeyTr(f.created_at) === archiveDate)
    : archivedFiles;

  async function handleWithdrawFile(f: ArticleFile) {
    if (!confirm(`"${f.file_name}" dosyası geri çekilecek. Emin misiniz?`)) return;
    setFileBusy(f.id);
    setFileErr("");
    setFileOk("");
    try {
      await withdrawAuthorFile(f.id);
      await reload();
      setFileOk(`"${f.file_name}" geri çekildi.`);
    } catch (e) {
      setFileErr(errMsg(e));
    } finally {
      setFileBusy(null);
    }
  }

  async function handleReplaceFile(f: ArticleFile, picked: File | null, existingTag: string | null) {
    if (!picked) return;
    setFileBusy(f.id);
    setFileErr("");
    setFileOk("");
    try {
      if (f.kind === "manuscript" && !picked.name.toLowerCase().endsWith(".pdf")) {
        throw new Error("Makale dosyası PDF (.pdf) olmalıdır.");
      }
      const nextName = existingTag ? `[${existingTag}] ${picked.name}` : picked.name;
      await replaceAuthorFile(article.id, f.id, f.kind as "manuscript" | "response", picked, nextName);
      await reload();
      setFileOk(`"${f.file_name}" yenisiyle değiştirildi.`);
    } catch (e) {
      setFileErr(errMsg(e));
    } finally {
      setFileBusy(null);
    }
  }

  return (
    <div className="space-y-6">
      <div>
        <div className="flex flex-wrap items-center justify-between gap-2 print:hidden">
          <Link href="/" className="text-sm text-slate-500 hover:text-slate-700">
            ← Ana sayfa
          </Link>
          {(isEditor || isAuthor) && (
            <Button variant="secondary" onClick={() => window.print()}>
              ISO 9001 Denetim Raporu Yazdır / PDF
            </Button>
          )}
        </div>
        <div className="mt-3 flex flex-wrap items-start justify-between gap-4">
          <div className="min-w-0 max-w-3xl">
            {article.doc_code && (
              <div className="mb-1.5 inline-flex items-center rounded-md bg-slate-100 px-2 py-0.5 font-mono text-xs font-medium text-slate-600 ring-1 ring-inset ring-slate-200">
                Doküman Kodu: {article.doc_code}
              </div>
            )}
            <h1 className="text-2xl font-semibold leading-snug text-slate-900 [overflow-wrap:anywhere]">{article.title}</h1>
            <p className="mt-2 text-sm text-slate-600 [overflow-wrap:anywhere]">
              {authors.map((a) => `${a.position}. ${a.name}`).join(" · ")}
            </p>
          </div>
          <div className="flex flex-col items-end gap-2">
            <StatusBadge status={article.status} />
            {article.journal_name && (
              <span className="text-xs text-slate-500">
                Dergi:{" "}
                {journalHref ? (
                  <a href={journalHref} target="_blank" rel="noopener noreferrer" className="text-indigo-700 hover:underline">
                    {article.journal_name}
                  </a>
                ) : (
                  article.journal_name
                )}
                {[article.journal_publisher, article.journal_quartile, article.journal_indexes]
                  .filter(Boolean)
                  .map((x) => ` · ${x}`)
                  .join("")}
              </span>
            )}
            {article.round > 1 && <span className="text-xs text-slate-500">Hakem turu: {article.round}</span>}
          </div>
        </div>
        {deadline && rem && (
          <div
            className={`mt-4 flex items-center justify-between rounded-lg px-4 py-3 text-sm ring-1 ring-inset ${
              rem.overdue ? "bg-rose-50 text-rose-800 ring-rose-200" : rem.urgent ? "bg-amber-50 text-amber-800 ring-amber-200" : "bg-indigo-50 text-indigo-800 ring-indigo-200"
            }`}
          >
            <span>
              {deadline.label}: <strong>{fmtDate(deadline.at)}</strong>
            </span>
            <span className="font-semibold">{rem.text}</span>
          </div>
        )}
      </div>

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_380px] print:block">
        <div className="min-w-0 space-y-6">
          <Card title="Abstract">
            <LinkifiedText text={article.abstract} className="text-sm leading-relaxed text-slate-700" />
          </Card>

          <Card
            title="Dosyalar (Güncel)"
            actions={
              archivedFiles.length > 0 ? (
                <button
                  type="button"
                  onClick={() => {
                    setArchiveOpen((o) => !o);
                    if (!archiveOpen && !archiveDate && archiveDates.length > 0) setArchiveDate("");
                  }}
                  className={`rounded-lg px-2.5 py-1 text-xs font-medium ring-1 ring-inset print:hidden ${
                    archiveOpen
                      ? "bg-indigo-50 text-indigo-700 ring-indigo-200"
                      : "bg-surface text-slate-600 ring-slate-300 hover:bg-slate-50"
                  }`}
                >
                  {archiveOpen ? "Arşivi gizle" : `Arşiv (${archivedFiles.length} eski belge)`}
                </button>
              ) : undefined
            }
          >
            {fileErr && (
              <div className="mb-3">
                <Alert>{fileErr}</Alert>
              </div>
            )}
            {fileOk && (
              <div className="mb-3">
                <Alert kind="success">{fileOk}</Alert>
              </div>
            )}
            {currentFiles.length === 0 ? (
              <p className="text-sm text-slate-500">Henüz dosya yok.</p>
            ) : (
              <ul className="divide-y divide-slate-100">
                {currentFiles.map((f) => {
                  const { tag: fileTag, displayName: displayFileName } = parseFileTag(f.file_name);
                  const canManage = canAuthorManageFiles && (f.kind === "manuscript" || f.kind === "response");
                  const busyThis = fileBusy === f.id;
                  return (
                    <li key={f.id} className="flex flex-wrap items-center gap-3 py-2.5">
                      <span className="grid h-9 w-9 shrink-0 place-items-center rounded-lg bg-slate-100 text-[10px] font-semibold uppercase text-slate-600">
                        {displayFileName.split(".").pop()?.slice(0, 4)}
                      </span>
                      <div className="min-w-0 flex-1">
                        <div className="flex min-w-0 items-center gap-1.5">
                          {fileTag && (
                            <span className="shrink-0 rounded bg-indigo-50 px-1.5 py-0.5 text-[11px] font-medium text-indigo-700">
                              {fileTag}
                            </span>
                          )}
                          <a
                            href={`/dosya?path=${encodeURIComponent(f.path)}`}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="block min-w-0 truncate text-left text-sm font-medium text-indigo-700 hover:underline"
                          >
                            {displayFileName}
                          </a>
                        </div>
                        <div className="text-xs text-slate-500">
                          {FILE_KIND_LABELS[f.kind]}
                          {f.version != null && (
                            <span className="ml-1.5 rounded bg-slate-100 px-1.5 py-0.5 font-mono text-[11px] font-medium text-slate-700">
                              v{f.version}
                            </span>
                          )}
                          {f.kind === "manuscript" && (
                            <span className="ml-1.5 font-medium text-emerald-700">(güncel)</span>
                          )}{" "}
                          · {f.kind === "reviewer_file" && !showReviewerNames ? "Hakem" : name(f.uploaded_by)} · {fmtDate(f.created_at)}
                        </div>
                      </div>
                      {canManage && (
                        <div className="flex shrink-0 items-center gap-2 print:hidden">
                          <label
                            className={`rounded-md px-2.5 py-1 text-xs font-medium ring-1 ring-inset ring-slate-300 ${
                              busyThis ? "cursor-wait opacity-50" : "cursor-pointer text-slate-700 hover:bg-slate-100"
                            }`}
                          >
                            {busyThis ? "İşleniyor…" : "Değiştir"}
                            <input
                              type="file"
                              disabled={!!fileBusy}
                              accept={f.kind === "manuscript" ? "application/pdf,.pdf" : undefined}
                              className="hidden"
                              onChange={(e) => {
                                const next = e.target.files?.[0] ?? null;
                                e.target.value = "";
                                handleReplaceFile(f, next, fileTag);
                              }}
                            />
                          </label>
                          <button
                            type="button"
                            disabled={!!fileBusy}
                            onClick={() => handleWithdrawFile(f)}
                            className="rounded-md px-2.5 py-1 text-xs font-medium text-rose-700 ring-1 ring-inset ring-rose-200 hover:bg-rose-50 disabled:opacity-50"
                          >
                            Geri çek
                          </button>
                        </div>
                      )}
                    </li>
                  );
                })}
              </ul>
            )}

            {archivedFiles.length > 0 && (
              <div className={`mt-4 border-t border-slate-200 pt-4 ${archiveOpen ? "block" : "hidden print:block"}`}>
                <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
                  <div className="text-xs font-semibold uppercase tracking-wide text-slate-500">
                    Belge Arşivi ({archivedFiles.length} eski sürüm)
                  </div>
                  <div className="flex items-center gap-2 print:hidden">
                    <label className="text-xs text-slate-500" htmlFor="archive-date-select">
                      Tarih:
                    </label>
                    <select
                      id="archive-date-select"
                      value={archiveDate}
                      onChange={(e) => setArchiveDate(e.target.value)}
                      className="rounded-lg border border-slate-300 bg-surface px-2.5 py-1 text-xs text-slate-800 outline-none focus:border-indigo-500"
                    >
                      <option value="">Tüm arşiv tarihleri ({archivedFiles.length})</option>
                      {archiveDates.map(([k, count]) => (
                        <option key={k} value={k}>
                          {fmtDateDay(k)} ({count} belge)
                        </option>
                      ))}
                    </select>
                  </div>
                </div>
                <ul className="divide-y divide-slate-100 rounded-lg border border-slate-200 bg-slate-50/50 px-3">
                  {shownArchived.map((f) => {
                    const { tag: fileTag, displayName: displayFileName } = parseFileTag(f.file_name);
                    const canManage = canAuthorManageFiles && (f.kind === "manuscript" || f.kind === "response");
                    return (
                      <li key={f.id} className="flex flex-wrap items-center gap-3 py-2">
                        <span className="grid h-8 w-8 shrink-0 place-items-center rounded-md bg-slate-200/70 text-[10px] font-semibold uppercase text-slate-600">
                          {displayFileName.split(".").pop()?.slice(0, 4)}
                        </span>
                        <div className="min-w-0 flex-1">
                          <div className="flex min-w-0 items-center gap-1.5">
                            {fileTag && (
                              <span className="shrink-0 rounded bg-slate-200/80 px-1.5 py-0.5 text-[10px] font-medium text-slate-700">
                                {fileTag}
                              </span>
                            )}
                            <a
                              href={`/dosya?path=${encodeURIComponent(f.path)}`}
                              target="_blank"
                              rel="noopener noreferrer"
                              className="block min-w-0 truncate text-left text-xs font-medium text-indigo-700 hover:underline"
                            >
                              {displayFileName}
                            </a>
                          </div>
                          <div className="text-[11px] text-slate-500">
                            {FILE_KIND_LABELS[f.kind]}
                            {f.version != null && (
                              <span className="ml-1 rounded bg-slate-200/70 px-1 py-0.5 font-mono text-[10px] text-slate-700">
                                v{f.version}
                              </span>
                            )}{" "}
                            · {f.kind === "reviewer_file" && !showReviewerNames ? "Hakem" : name(f.uploaded_by)} · {fmtDate(f.created_at)}
                          </div>
                        </div>
                        {canManage && (
                          <button
                            type="button"
                            disabled={!!fileBusy}
                            onClick={() => handleWithdrawFile(f)}
                            className="shrink-0 text-xs text-rose-700 hover:underline disabled:opacity-50 print:hidden"
                          >
                            Geri çek
                          </button>
                        )}
                      </li>
                    );
                  })}
                </ul>
              </div>
            )}
          </Card>

          {assignments.length > 0 && (isEditor || isAuthor) && (
            <Card title={`Hakem değerlendirmeleri (Tur ${article.round})`}>
              <ul className="space-y-3">
                {assignments.map((r, i) => (
                  <li key={r.reviewer_id ?? `anon-${i}`} className="rounded-lg border border-slate-200 p-3">
                    <div className="flex items-center justify-between">
                      <span className="text-sm font-medium text-slate-800">
                        {r.reviewer_label || (showReviewerNames ? name(r.reviewer_id) : `Hakem ${i + 1}`)}
                      </span>
                      <span
                        className={`text-xs font-medium ${
                          r.decision === "approve" ? "text-emerald-700" : r.decision === "revision" ? "text-amber-700" : "text-slate-500"
                        }`}
                      >
                        {r.decision === "approve" ? "Onayladı" : r.decision === "revision" ? "Revizyon istedi" : "Dönüş yapmadı"}
                      </span>
                    </div>
                    {r.note && <LinkifiedText text={r.note} className="mt-2 text-sm text-slate-600" />}
                    {r.decided_at && <p className="mt-1 text-xs text-slate-400">{fmtDate(r.decided_at)}</p>}
                  </li>
                ))}
              </ul>
            </Card>
          )}

          {(isEditor || isAuthor) && (upChecks.length > 0 || subChecks.length > 0) && (
            <Card title="ISO 9001 Kalite Kontrol Kanıtları">
              <div className="space-y-3 text-sm">
                {subChecks.map((c) => {
                  const okCount = CHECKLIST.filter((m) => c.items?.[m.key]).length;
                  return (
                    <div key={`sub-${c.id}`} className="rounded-lg border border-teal-200 bg-teal-50/40 p-3">
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <span className="font-medium text-slate-900">
                          Gönderim Kontrol Listesi ({okCount}/{CHECKLIST.length} madde onaylı)
                        </span>
                        <span className="text-xs text-slate-500">{fmtDate(c.created_at)}</span>
                      </div>
                      <div className="mt-1 text-xs text-slate-600">
                        Onaylayan: {name(c.user_id)}
                        {c.journal_name ? ` · Hedef Dergi: ${c.journal_name}` : ""}
                      </div>
                    </div>
                  );
                })}
                {upChecks.map((c) => (
                  <div key={`up-${c.id}`} className="rounded-lg border border-slate-200 p-3">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <span className="font-medium text-slate-900">
                        Yükleme Öncesi Kontrol Listesi ({c.items.length}/{UPLOAD_CHECKLIST.length} madde onaylı)
                      </span>
                      <span className="text-xs text-slate-500">{fmtDate(c.created_at)}</span>
                    </div>
                    <div className="mt-1 text-xs text-slate-600">
                      Onaylayan: {name(c.user_id)} · Aşama: {STATUS_INFO[c.status]?.label ?? c.status}
                    </div>
                  </div>
                ))}
              </div>
            </Card>
          )}

          <Card title="Süreç geçmişi">
            <ol className="relative min-w-0 space-y-5 border-l border-slate-200 pl-5">
              {events.map((e) => (
                <li key={e.id} className="relative min-w-0">
                  <span className="absolute -left-[25px] top-1.5 h-2.5 w-2.5 rounded-full bg-indigo-500 ring-4 ring-surface" />
                  <div className="text-sm font-medium text-slate-800 [overflow-wrap:anywhere]">{e.action}</div>
                  <div className="text-xs text-slate-500">
                    {fmtDate(e.created_at)}
                    {isReviewerOnly || (e.action.toLocaleLowerCase("tr").includes("hakem") && !showReviewerNames)
                      ? ""
                      : ` · ${name(e.actor_id)}`}
                  </div>
                  {e.note && (
                    <LinkifiedText
                      text={e.note}
                      className="mt-1.5 rounded-lg bg-slate-50 px-3 py-2 text-sm text-slate-700"
                    />
                  )}
                </li>
              ))}
            </ol>
          </Card>
        </div>

        <div className="min-w-0 lg:sticky lg:top-20 lg:self-start print:hidden">
          <ActionPanel data={data} isAuthor={isAuthor} reload={reload} now={now} />
        </div>
      </div>
    </div>
  );
}
