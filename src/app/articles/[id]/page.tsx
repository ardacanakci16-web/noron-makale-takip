"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import { useCallback, useEffect, useMemo, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { Alert, Card, Spinner, StatusBadge, useNow } from "@/components/ui";
import { ActionPanel } from "@/components/ActionPanel";
import { FILE_KIND_LABELS, fmtDate, remaining } from "@/lib/constants";
import { errMsg, sb } from "@/lib/supabase";
import type { ArticleData, Profile } from "@/lib/types";

export default function ArticlePage() {
  const { id } = useParams<{ id: string }>();
  const { user, isEditor } = useAuth();
  const [data, setData] = useState<ArticleData | null>(null);
  const [notFound, setNotFound] = useState(false);
  const now = useNow();

  const load = useCallback(async () => {
    await sb().rpc("check_deadlines");
    const [a, au, f, ev, as, pp] = await Promise.all([
      sb().from("articles").select("*").eq("id", id).maybeSingle(),
      sb().from("article_authors").select("*").eq("article_id", id).order("position"),
      sb().from("article_files").select("*").eq("article_id", id).order("created_at", { ascending: false }),
      sb().from("article_events").select("*").eq("article_id", id).order("created_at", { ascending: false }),
      sb().from("reviewer_assignments").select("*").eq("article_id", id).order("assigned_at"),
      sb().from("profiles").select("id,email,full_name"),
    ]);
    if (!a.data) {
      setNotFound(true);
      return;
    }
    setData({
      article: a.data,
      authors: au.data ?? [],
      files: f.data ?? [],
      events: ev.data ?? [],
      assignments: as.data ?? [],
      people: new Map((pp.data ?? []).map((p: Profile) => [p.id, p])),
    });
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

  const deadline =
    article.status === "under_review"
      ? { label: "Hakem değerlendirme süresi", at: article.review_deadline }
      : article.status === "submit_window"
        ? { label: "Submit izni bitişi", at: article.submit_deadline }
        : article.status === "journal_revision"
          ? { label: "Dergi revizyon son tarihi", at: article.journal_deadline }
          : null;
  const rem = deadline ? remaining(deadline.at, now) : null;

  // Hakem sonuçları: editörler isimleri görür, yazarlar "Hakem 1/2/3" olarak görür
  const showReviewerNames = isEditor;
  const isReviewerOnly = !isEditor && !isAuthor;

  return (
    <div className="space-y-6">
      <div>
        <Link href="/" className="text-sm text-slate-500 hover:text-slate-700">
          ← Ana sayfa
        </Link>
        <div className="mt-3 flex flex-wrap items-start justify-between gap-4">
          <div className="max-w-3xl">
            <h1 className="text-2xl font-semibold leading-snug text-slate-900">{article.title}</h1>
            <p className="mt-2 text-sm text-slate-600">
              {authors.map((a) => `${a.position}. ${a.name}`).join(" · ")}
            </p>
          </div>
          <div className="flex flex-col items-end gap-2">
            <StatusBadge status={article.status} />
            {article.journal_name && (
              <span className="text-xs text-slate-500">
                Dergi:{" "}
                {article.journal_url ? (
                  <a href={article.journal_url} target="_blank" rel="noopener" className="text-indigo-700 hover:underline">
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

      <div className="grid gap-6 lg:grid-cols-[1fr_380px]">
        <div className="space-y-6">
          <Card title="Abstract">
            <p className="whitespace-pre-line text-sm leading-relaxed text-slate-700">{article.abstract}</p>
          </Card>

          <Card title="Dosyalar">
            {files.length === 0 ? (
              <p className="text-sm text-slate-500">Henüz dosya yok.</p>
            ) : (
              <ul className="divide-y divide-slate-100">
                {files
                  .filter((f) => !(isReviewerOnly && f.kind === "reviewer_file" && f.uploaded_by !== user?.id))
                  .map((f, i) => (
                    <li key={f.id} className="flex items-center gap-3 py-2.5">
                      <span className="grid h-9 w-9 shrink-0 place-items-center rounded-lg bg-slate-100 text-[10px] font-semibold uppercase text-slate-600">
                        {f.file_name.split(".").pop()?.slice(0, 4)}
                      </span>
                      <div className="min-w-0 flex-1">
                        <a
                          href={`/dosya?path=${encodeURIComponent(f.path)}`}
                          target="_blank"
                          rel="noopener"
                          className="block truncate text-left text-sm font-medium text-indigo-700 hover:underline"
                        >
                          {f.file_name}
                        </a>
                        <div className="text-xs text-slate-500">
                          {FILE_KIND_LABELS[f.kind]}
                          {f.kind === "manuscript" && i === files.findIndex((x) => x.kind === "manuscript") && (
                            <span className="ml-1 font-medium text-emerald-700">(güncel)</span>
                          )}{" "}
                          · {f.kind === "reviewer_file" && !showReviewerNames ? "Hakem" : name(f.uploaded_by)} · {fmtDate(f.created_at)}
                        </div>
                      </div>
                    </li>
                  ))}
              </ul>
            )}
          </Card>

          {assignments.length > 0 && (isEditor || isAuthor) && (
            <Card title={`Hakem değerlendirmeleri (Tur ${article.round})`}>
              <ul className="space-y-3">
                {assignments.map((r, i) => (
                  <li key={r.reviewer_id} className="rounded-lg border border-slate-200 p-3">
                    <div className="flex items-center justify-between">
                      <span className="text-sm font-medium text-slate-800">
                        {showReviewerNames ? name(r.reviewer_id) : `Hakem ${i + 1}`}
                      </span>
                      <span
                        className={`text-xs font-medium ${
                          r.decision === "approve" ? "text-emerald-700" : r.decision === "revision" ? "text-amber-700" : "text-slate-500"
                        }`}
                      >
                        {r.decision === "approve" ? "Onayladı" : r.decision === "revision" ? "Revizyon istedi" : "Dönüş yapmadı"}
                      </span>
                    </div>
                    {r.note && <p className="mt-2 whitespace-pre-line text-sm text-slate-600">{r.note}</p>}
                    {r.decided_at && <p className="mt-1 text-xs text-slate-400">{fmtDate(r.decided_at)}</p>}
                  </li>
                ))}
              </ul>
            </Card>
          )}

          <Card title="Süreç geçmişi">
            <ol className="relative space-y-5 border-l border-slate-200 pl-5">
              {events.map((e) => (
                <li key={e.id} className="relative">
                  <span className="absolute -left-[25px] top-1.5 h-2.5 w-2.5 rounded-full bg-indigo-500 ring-4 ring-surface" />
                  <div className="text-sm font-medium text-slate-800">{e.action}</div>
                  <div className="text-xs text-slate-500">
                    {fmtDate(e.created_at)} · {isReviewerOnly || (e.action.includes("hakem") && !showReviewerNames) ? "" : name(e.actor_id)}
                  </div>
                  {e.note && (
                    <p className="mt-1.5 whitespace-pre-line rounded-lg bg-slate-50 px-3 py-2 text-sm text-slate-700">{e.note}</p>
                  )}
                </li>
              ))}
            </ol>
          </Card>
        </div>

        <div className="lg:sticky lg:top-24 lg:self-start">
          <ActionPanel data={data} isAuthor={isAuthor} reload={reload} now={now} />
        </div>
      </div>
    </div>
  );
}
