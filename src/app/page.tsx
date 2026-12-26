"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { Card, Spinner, StatusBadge, useNow } from "@/components/ui";
import { AUTHOR_ACTION_STATUSES, STATUS_INFO, fmtDate, remaining } from "@/lib/constants";
import { sb } from "@/lib/supabase";
import type { Article, ArticleAuthor, Assignment, Status } from "@/lib/types";

type Row = Article & { article_authors: ArticleAuthor[] };

export default function Dashboard() {
  const { user, has, isEditor } = useAuth();
  const [rows, setRows] = useState<Row[] | null>(null);
  const [myAssignments, setMyAssignments] = useState<Assignment[]>([]);
  const [filter, setFilter] = useState<Status | "all" | "active">("active");
  const now = useNow();

  const load = useCallback(async () => {
    if (!user) return;
    await sb().rpc("check_deadlines");
    const [{ data: a }, { data: ra }] = await Promise.all([
      sb().from("articles").select("*, article_authors(*)").order("updated_at", { ascending: false }),
      sb().from("reviewer_assignments").select("*").eq("reviewer_id", user.id),
    ]);
    setRows((a as Row[]) ?? []);
    setMyAssignments(ra ?? []);
  }, [user]);

  useEffect(() => {
    load();
  }, [load]);

  const mine = useMemo(
    () => (rows ?? []).filter((r) => r.owner_id === user?.id || r.article_authors.some((x) => x.user_id === user?.id)),
    [rows, user],
  );

  const reviewing = useMemo(() => {
    const ids = new Map(myAssignments.map((x) => [x.article_id, x]));
    return (rows ?? []).filter((r) => ids.has(r.id)).map((r) => ({ ...r, my: ids.get(r.id)! }));
  }, [rows, myAssignments]);

  const editorTodo = useMemo(() => {
    const conflictSt: Status[] = [];
    const opsSt: Status[] = [];
    if (has("primary_editor")) {
      conflictSt.push("editor1_review");
      opsSt.push("submit_expired", "submit_declared", "journal_revision_done");
    }
    if (has("secondary_editor")) conflictSt.push("editor2_review");
    if (has("primary_editor") || has("secondary_editor")) {
      conflictSt.push("reviewer_assignment");
      opsSt.push("journal_rejected");
    }
    return (rows ?? []).filter((r) => (conflictSt.includes(r.status) && !mine.includes(r)) || opsSt.includes(r.status));
  }, [rows, has, mine]);

  const journalRevisionList = useMemo(() => {
    if (!has("primary_editor")) return [];
    const order: Partial<Record<Status, number>> = { journal_revision_done: 0, submitted: 1, journal_revision: 2 };
    return (rows ?? [])
      .filter((r) => ["submitted", "journal_revision", "journal_revision_done"].includes(r.status))
      .sort((a, b) => (order[a.status] ?? 9) - (order[b.status] ?? 9));
  }, [rows, has]);

  const all = useMemo(() => {
    const list = rows ?? [];
    if (filter === "all") return list;
    if (filter === "active") return list.filter((r) => !["accepted", "archived"].includes(r.status));
    return list.filter((r) => r.status === filter);
  }, [rows, filter]);

  if (!rows) return <Spinner />;

  const myTodo = mine.filter((r) => AUTHOR_ACTION_STATUSES.includes(r.status)).length;
  const reviewTodo = reviewing.filter((r) => r.status === "under_review" && !r.my.decision).length;

  return (
    <div className="space-y-8">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold text-slate-900">Ana Sayfa</h1>
          <p className="mt-1 text-sm text-slate-500">Makalelerinizi ve size bekleyen işlemleri buradan takip edin.</p>
        </div>
        <Link
          href="/articles/new"
          className="rounded-lg bg-indigo-600 px-4 py-2.5 text-sm font-medium text-white shadow-sm hover:brightness-90"
        >
          + Yeni makale ekle
        </Link>
      </div>

      <div className="grid gap-4 sm:grid-cols-3">
        <Stat label="Makalelerim" value={mine.length} />
        <Stat label="İşlem bekleyen makalem" value={myTodo} highlight={myTodo > 0} />
        {has("reviewer") ? (
          <Stat label="Bekleyen hakem değerlendirmem" value={reviewTodo} highlight={reviewTodo > 0} />
        ) : isEditor ? (
          <Stat label="Editör işlemi bekleyen" value={editorTodo.length} highlight={editorTodo.length > 0} />
        ) : (
          <Stat label="Kabul edilen makalem" value={mine.filter((r) => r.status === "accepted").length} />
        )}
      </div>

      <Card title="Makalelerim">
        {mine.length === 0 ? (
          <Empty text="Henüz makaleniz yok." cta />
        ) : (
          <ArticleTable rows={mine} now={now} highlightAuthor />
        )}
      </Card>

      {has("reviewer") && (
        <Card title="Hakem olarak atandığım makaleler">
          {reviewing.length === 0 ? (
            <Empty text="Size atanmış makale yok." />
          ) : (
            <ul className="divide-y divide-slate-100">
              {reviewing.map((r) => {
                const rem = r.status === "under_review" ? remaining(r.review_deadline, now) : null;
                return (
                  <li key={r.id}>
                    <Link href={`/articles/${r.id}`} className="flex flex-wrap items-center gap-3 py-3 hover:bg-slate-50">
                      <span className="flex-1 font-medium text-slate-800">{r.title}</span>
                      {r.status === "under_review" ? (
                        r.my.decision ? (
                          <span className="text-xs text-slate-500">
                            Kararınız: {r.my.decision === "approve" ? "Onay" : "Revizyon"}
                          </span>
                        ) : (
                          <span className={`text-xs font-medium ${rem?.urgent ? "text-rose-700" : "text-violet-700"}`}>
                            Değerlendirme bekliyor · {rem?.text}
                          </span>
                        )
                      ) : (
                        <StatusBadge status={r.status} />
                      )}
                    </Link>
                  </li>
                );
              })}
            </ul>
          )}
        </Card>
      )}

      {isEditor && (
        <>
          {editorTodo.length > 0 && (
            <Card title="Editör işlemi bekleyenler">
              <ArticleTable rows={editorTodo} now={now} />
            </Card>
          )}
          {has("primary_editor") && (
            <Card title="Dergi Revizyonu (1. Editör)">
              {journalRevisionList.length === 0 ? (
                <Empty text="Dergiye gönderilmiş veya dergi revizyonunda olan makale yok." />
              ) : (
                <JournalRevisionTable rows={journalRevisionList} now={now} />
              )}
            </Card>
          )}
          <Card
            title="Tüm makaleler"
            actions={
              <select
                value={filter}
                onChange={(e) => setFilter(e.target.value as typeof filter)}
                className="rounded-lg border border-slate-300 px-2 py-1 text-sm"
              >
                <option value="active">Aktif olanlar</option>
                <option value="all">Tümü</option>
                {(Object.keys(STATUS_INFO) as Status[]).map((s) => (
                  <option key={s} value={s}>
                    {STATUS_INFO[s].label}
                  </option>
                ))}
              </select>
            }
          >
            {all.length === 0 ? <Empty text="Bu filtrede makale yok." /> : <ArticleTable rows={all} now={now} />}
          </Card>
        </>
      )}
    </div>
  );
}

function Stat({ label, value, highlight }: { label: string; value: number; highlight?: boolean }) {
  return (
    <div className={`rounded-xl border bg-surface p-5 shadow-sm ${highlight ? "border-indigo-200" : "border-slate-200"}`}>
      <div className="text-sm text-slate-500">{label}</div>
      <div className={`mt-1 text-3xl font-semibold ${highlight ? "text-indigo-700" : "text-slate-900"}`}>{value}</div>
    </div>
  );
}

function Empty({ text, cta }: { text: string; cta?: boolean }) {
  return (
    <div className="py-8 text-center text-sm text-slate-500">
      {text}{" "}
      {cta && (
        <Link href="/articles/new" className="font-medium text-indigo-700 hover:underline">
          İlk makalenizi ekleyin.
        </Link>
      )}
    </div>
  );
}

function deadlineFor(r: Article) {
  if (r.status === "under_review") return r.review_deadline;
  if (r.status === "submit_window") return r.submit_deadline;
  if (r.status === "journal_revision") return r.journal_deadline;
  return null;
}

function JournalRevisionTable({ rows, now }: { rows: Row[]; now: number }) {
  return (
    <div className="-mx-5 -my-5 overflow-x-auto">
      <table className="w-full text-sm">
        <thead className="bg-slate-50 text-left text-xs uppercase tracking-wide text-slate-500">
          <tr>
            <th className="px-5 py-2.5 font-medium">Başlık</th>
            <th className="px-5 py-2.5 font-medium">Dergi</th>
            <th className="px-5 py-2.5 font-medium">Durum</th>
            <th className="px-5 py-2.5 font-medium">Süre</th>
            <th className="px-5 py-2.5 font-medium">İşlem</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-slate-100">
          {rows.map((r) => {
            const rem = remaining(deadlineFor(r), now);
            const action =
              r.status === "journal_revision_done"
                ? { href: `/articles/${r.id}#dergi-revizyonu-onay`, text: "Revizyonu onayla →", cls: "text-blue-700 font-semibold" }
                : r.status === "submitted"
                  ? { href: `/articles/${r.id}#dergi-revizyonu`, text: "Dergi revizyonu / şablon gönder →", cls: "text-indigo-700 font-medium" }
                  : { href: `/articles/${r.id}`, text: "Yazar düzenliyor →", cls: "text-amber-700" };
            return (
              <tr key={r.id} className="hover:bg-slate-50">
                <td className="max-w-xs px-5 py-3">
                  <Link href={action.href} className="font-medium text-slate-900 hover:text-indigo-700">
                    {r.doc_code && <span className="mr-1.5 font-mono text-xs text-slate-500">[{r.doc_code}]</span>}
                    {r.title}
                  </Link>
                  <div className="mt-0.5 text-xs text-slate-500">
                    {[...r.article_authors]
                      .sort((a, b) => a.position - b.position)
                      .map((a) => a.name)
                      .join(", ")}
                  </div>
                </td>
                <td className="px-5 py-3 text-slate-600">{r.journal_name || "-"}</td>
                <td className="px-5 py-3">
                  <StatusBadge status={r.status} />
                </td>
                <td className={`whitespace-nowrap px-5 py-3 text-xs ${rem?.overdue || rem?.urgent ? "font-medium text-rose-700" : "text-slate-600"}`}>
                  {rem?.text ?? "-"}
                </td>
                <td className="whitespace-nowrap px-5 py-3 text-xs">
                  <Link href={action.href} className={`hover:underline ${action.cls}`}>
                    {action.text}
                  </Link>
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

function ArticleTable({ rows, now, highlightAuthor }: { rows: Row[]; now: number; highlightAuthor?: boolean }) {
  return (
    <div className="-mx-5 -my-5 overflow-x-auto">
      <table className="w-full text-sm">
        <thead className="bg-slate-50 text-left text-xs uppercase tracking-wide text-slate-500">
          <tr>
            <th className="px-5 py-2.5 font-medium">Başlık</th>
            <th className="px-5 py-2.5 font-medium">Yazarlar</th>
            <th className="px-5 py-2.5 font-medium">Durum</th>
            <th className="px-5 py-2.5 font-medium">Süre</th>
            <th className="px-5 py-2.5 font-medium">Güncelleme</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-slate-100">
          {rows.map((r) => {
            const rem = remaining(deadlineFor(r), now);
            const needsMe = highlightAuthor && AUTHOR_ACTION_STATUSES.includes(r.status);
            return (
              <tr key={r.id} className="hover:bg-slate-50">
                <td className="max-w-xs px-5 py-3">
                  <Link href={`/articles/${r.id}`} className="font-medium text-slate-900 hover:text-indigo-700">
                    {r.doc_code && <span className="mr-1.5 font-mono text-xs text-slate-500">[{r.doc_code}]</span>}
                    {r.title}
                  </Link>
                  {needsMe && <div className="mt-0.5 text-xs font-medium text-amber-700">İşleminizi bekliyor</div>}
                </td>
                <td className="px-5 py-3 text-slate-600">
                  {[...r.article_authors]
                    .sort((a, b) => a.position - b.position)
                    .map((a) => a.name)
                    .join(", ")}
                </td>
                <td className="px-5 py-3">
                  <StatusBadge status={r.status} />
                </td>
                <td className={`whitespace-nowrap px-5 py-3 text-xs ${rem?.overdue || rem?.urgent ? "font-medium text-rose-700" : "text-slate-600"}`}>
                  {rem?.text ?? "-"}
                </td>
                <td className="whitespace-nowrap px-5 py-3 text-xs text-slate-500">{fmtDate(r.updated_at)}</td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}
