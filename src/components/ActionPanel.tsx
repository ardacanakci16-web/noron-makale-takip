"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useAuth } from "./AuthProvider";
import { AuthorsEditor, slotsFromAuthors, slotsToRows, usePeople, type AuthorSlot } from "./AuthorsEditor";
import { Alert, Button, Card, Field, FileInput, LinkifiedText, MultiFileInput, TaggedFileUploader, inputCls, type TaggedFile } from "./ui";
import { JournalFields, journalError, journalFromArticle, journalRpcArgs, type Journal } from "./JournalFields";
import { UploadChecklist, checkedKeys, checklistDone, type Checks } from "./UploadChecklist";
import { CHECKLIST, STATUS_INFO, fmtDate, remaining } from "@/lib/constants";
import { errMsg, removeArticleFolder, sb, uploadArticleFile } from "@/lib/supabase";
import type { ArticleData, Profile, Status } from "@/lib/types";

const AUTHOR_EDITABLE: Status[] = ["draft", "editor1_review", "editor_revision", "reviewer_revision", "rework", "journal_revision"];

type Props = { data: ArticleData; isAuthor: boolean; reload: () => Promise<void>; now: number };

/** Ortak çalıştırıcı: busy/hata durumunu yönetir */
function useRunner(reload: () => Promise<void>) {
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState("");
  const [ok, setOk] = useState("");
  async function run(key: string, fn: () => Promise<void>, success?: string) {
    setBusy(key);
    setError("");
    setOk("");
    try {
      await fn();
      await reload();
      if (success) setOk(success);
    } catch (e) {
      setError(errMsg(e));
    } finally {
      setBusy(null);
    }
  }
  return { busy, error, ok, run };
}

async function rpc(name: string, args: Record<string, unknown>) {
  const { error } = await sb().rpc(name, args);
  if (error) throw error;
}

export function ActionPanel(props: Props) {
  const { has, user } = useAuth();
  const { article, assignments } = props.data;
  const s = article.status;
  const isEd = has("primary_editor") || has("secondary_editor");
  const myAssignment = assignments.find((a) => a.reviewer_id === user?.id);

  const blocks: React.ReactNode[] = [];

  if (props.isAuthor && AUTHOR_EDITABLE.includes(s)) blocks.push(<EditArticle key="edit" {...props} />);
  if (props.isAuthor) blocks.push(<AuthorActions key="author" {...props} />);
  if (myAssignment && s === "under_review") blocks.push(<ReviewerActions key="rev" {...props} />);
  if (isEd) blocks.push(<EditorActions key="ed" {...props} />);
  if (has("primary_editor")) blocks.push(<DeleteArticle key="del" {...props} />);

  return (
    <div className="space-y-4">
      {blocks}
      <Card title="Durum">
        <p className="text-sm text-slate-600">{describe(s)}</p>
      </Card>
    </div>
  );
}

function describe(s: ArticleData["article"]["status"]) {
  const map: Partial<Record<typeof s, string>> = {
    draft: "Makale taslak durumda; derlenmiş PDF yüklenip gönderilmesi bekleniyor.",
    editor1_review: "Birincil Editörün onayı bekleniyor.",
    editor2_review: "Birincil Editör onayladı, İkincil Editörün onayı bekleniyor.",
    editor_revision: "Editör revizyon istedi. Yazar düzeltip yeniden gönderdiğinde süreç Birincil Editörden yeniden başlar.",
    reviewer_assignment: "İki editör de onayladı. 3 iç hakemin atanması bekleniyor.",
    under_review:
      "3 iç hakem değerlendiriyor. 3 onayla veya süre dolduğunda 2 onayla (revizyon talebi yoksa) yazara 24 saatlik submit izni açılır.",
    reviewer_revision: "Hakemlerden revizyon talebi geldi. Yazar düzelttiğinde aynı hakemlere yeniden gider.",
    submit_window: "Yazarın 24 saat içinde kontrol listesini onaylayarak gönderim bildirimi yapması bekleniyor.",
    submit_expired: "24 saatlik submit izni doldu. Birincil Editör izni yeniden açabilir.",
    submit_declared: "Yazar gönderim bildirimini yaptı. Birincil Editörün 'Submitlenmiştir' durumunu işlemesi bekleniyor.",
    submitted: "Makale dergiye gönderildi. Dergiden yanıt bekleniyor; revizyon gelirse Birincil Editör dergi revizyonu başlatarak makaleyi düzenlemeye açar.",
    journal_revision: "Birincil Editör dergi revizyonu başlattı ve makaleyi düzenlemeye açtı. Yazar güncel PDF'i yükleyip gönderdiğinde makale yeniden Birincil Editör → İkincil Editör → 3 iç hakem onayından geçer.",
    journal_revision_done: "Dergi revizyonu tamamlandı. Birincil Editör onayından başlayarak süreç ilerler.",
    journal_rejected: "Dergiden red geldi. Editörler yeni dergi için düzenleme veya arşivleme kararı verecek.",
    rework: "Makale yeni dergi için düzenleniyor. Yazar güncel PDF'i yüklediğinde 24 saatlik submit izni açılır.",
    accepted: "Makale dergi tarafından kabul edildi. 🎉",
    archived: "Makale arşivlendi.",
  };
  return map[s] ?? STATUS_INFO[s].label;
}

/* --------------------------------- YAZAR --------------------------------- */

function AuthorActions({ data, reload }: Props) {
  const { article, files } = data;
  const s = article.status;
  const { busy, error, ok, run } = useRunner(reload);
  const [pdf, setPdf] = useState<File | null>(null);
  const [extraFiles, setExtraFiles] = useState<TaggedFile[]>([]);
  const [note, setNote] = useState("");
  const [checks, setChecks] = useState<Record<string, boolean>>({});
  const [journal, setJournal] = useState(article.journal_name ?? "");
  const [upChecks, setUpChecks] = useState<Checks>({});

  const hasManuscript = files.some((f) => f.kind === "manuscript");

  if (["draft", "editor_revision", "reviewer_revision", "rework", "journal_revision"].includes(s)) {
    const isDraft = s === "draft";
    const titles: Record<string, string> = {
      draft: "Makaleyi gönder",
      editor_revision: "Editör revizyonunu gönder",
      reviewer_revision: "Hakem revizyonunu gönder",
      rework: "Yeni dergi için güncel hali yükle",
      journal_revision: "Dergi revizyonunu gönder",
    };
    const pdfRequired = !(isDraft && hasManuscript);
    return (
      <Card title={titles[s]}>
        <div className="min-w-0 space-y-4">
          {s === "journal_revision" ? (
            <Alert kind="info">
              Dergi revizyonu notlarını, dergi şablonunu ve hakem dosyalarını <strong>Süreç geçmişi</strong> ve{" "}
              <strong>Dosyalar</strong> bölümünden inceleyin. Güncel PDF&apos;i yükleyip gönderdiğinizde makale yeniden{" "}
              <strong>Birincil Editör → İkincil Editör → 3 iç hakem</strong> onay sürecinden geçer.
            </Alert>
          ) : s !== "draft" ? (
            <Alert kind="info">
              Revizyon notlarını <strong>Süreç geçmişi</strong> ve <strong>Dosyalar</strong> bölümünden inceleyin.
            </Alert>
          ) : null}
          <Field
            asDiv
            label={
              s === "journal_revision"
                ? "Güncel revize edilmiş PDF"
                : pdfRequired
                  ? "Güncel derlenmiş PDF"
                  : "Derlenmiş PDF (yüklendi, isterseniz değiştirin)"
            }
          >
            <FileInput file={pdf} onChange={setPdf} accept="application/pdf,.pdf" />
          </Field>
          <Field
            asDiv
            label={isDraft ? "Ek dosyalar (isteğe bağlı — sayı sınırı yok)" : "Ek revizyon / yanıt dosyaları (isteğe bağlı — sayı sınırı yok)"}
            hint="Önce dosya türünü belirleyip ardından dosyayı ekleyin; dilediğiniz kadar dosya yükleyebilirsiniz."
          >
            <TaggedFileUploader items={extraFiles} setItems={setExtraFiles} />
          </Field>
          {!isDraft && (
            <Field label={s === "journal_revision" ? "Yapılan değişiklikler / 1. Editöre not" : "Yapılan değişiklikler / not"}>
              <textarea className={`${inputCls} min-h-24`} value={note} onChange={(e) => setNote(e.target.value)} />
            </Field>
          )}
          <div>
            <div className="mb-2 text-sm font-medium text-slate-700">Gönderim öncesi kontrol listesi</div>
            <UploadChecklist checks={upChecks} setChecks={setUpChecks} />
          </div>
          {error && <Alert>{error}</Alert>}
          {ok && <Alert kind="success">{ok}</Alert>}
          <Button
            className="w-full"
            disabled={!checklistDone(upChecks)}
            busy={busy === "submit"}
            onClick={() =>
              run(
                "submit",
                async () => {
                  if (pdfRequired && !pdf) throw new Error("Güncel PDF dosyasını yükleyin.");
                  if (pdf && !pdf.name.toLowerCase().endsWith(".pdf")) throw new Error("Makale dosyası PDF olmalıdır.");
                  if (pdf) await uploadArticleFile(article.id, "manuscript", pdf);
                  for (const item of extraFiles) {
                    await uploadArticleFile(article.id, "response", item.file, `[${item.label}] ${item.file.name}`);
                  }
                  await rpc("author_submit", { p_article: article.id, p_note: note || null, p_checklist: checkedKeys(upChecks) });
                  setUpChecks({});
                  setPdf(null);
                  setExtraFiles([]);
                  setNote("");
                },
                s === "journal_revision" ? "Dergi revizyonu Birincil Editör onayına gönderildi." : "Gönderildi.",
              )
            }
          >
            {s === "journal_revision" ? "Gönder (1. Editör onayına)" : "Gönder"}
          </Button>
        </div>
      </Card>
    );
  }

  if (s === "submit_window") {
    const allChecked = CHECKLIST.every((c) => checks[c.key]);
    return (
      <Card title="Gönderim bildirimi (24 saat)">
        <div className="space-y-4">
          <p className="text-sm text-slate-600">
            Makalenin dergiye gönderilmesi için aşağıdaki maddeleri onaylayın. Bildirim tüm editörlere iletilir.
          </p>
          <ul className="space-y-2.5">
            {CHECKLIST.map((c, i) => (
              <li key={c.key}>
                <label className="flex cursor-pointer gap-3 rounded-lg border border-slate-200 p-3 text-sm hover:bg-slate-50">
                  <input
                    type="checkbox"
                    className="mt-0.5 h-4 w-4 accent-indigo-600"
                    checked={!!checks[c.key]}
                    onChange={(e) => setChecks({ ...checks, [c.key]: e.target.checked })}
                  />
                  <span>
                    <span className="font-medium text-slate-500">{i + 1}.</span> {c.label}
                  </span>
                </label>
              </li>
            ))}
          </ul>
          <Field label="Hedef dergi">
            <input className={inputCls} value={journal} onChange={(e) => setJournal(e.target.value)} placeholder="Dergi adı" />
          </Field>
          {error && <Alert>{error}</Alert>}
          <Button
            className="w-full"
            disabled={!allChecked || !journal.trim()}
            busy={busy === "declare"}
            onClick={() =>
              run("declare", () => rpc("declare_submission", { p_article: article.id, p_items: checks, p_journal: journal }))
            }
          >
            Gönderim bildirimini yap
          </Button>
        </div>
      </Card>
    );
  }

  if (ok) return <Alert kind="success">{ok}</Alert>;
  return null;
}

/* --------------------------------- HAKEM --------------------------------- */

function ReviewerActions({ data, reload, now }: Props) {
  const { user } = useAuth();
  const { article, assignments } = data;
  const mine = assignments.find((a) => a.reviewer_id === user?.id)!;
  const { busy, error, run } = useRunner(reload);
  const [note, setNote] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const rem = remaining(article.review_deadline, now);

  if (mine.decision) {
    return (
      <Card title="Hakem değerlendirmeniz">
        <p className="text-sm text-slate-700">
          Kararınız: <strong>{mine.decision === "approve" ? "Onay" : "Revizyon"}</strong> ({fmtDate(mine.decided_at)})
        </p>
        {mine.note && <LinkifiedText text={mine.note} className="mt-2 text-sm text-slate-600" />}
      </Card>
    );
  }
  if (rem?.overdue) {
    return (
      <Card title="Hakem değerlendirmeniz">
        <Alert>Değerlendirme süresi doldu.</Alert>
      </Card>
    );
  }

  const decide = (decision: "approve" | "revision") =>
    run(decision, async () => {
      if (decision === "revision" && !note.trim()) throw new Error("Revizyon için not yazmalısınız.");
      if (file) await uploadArticleFile(article.id, "reviewer_file", file);
      await rpc("reviewer_decide", { p_article: article.id, p_decision: decision, p_note: note || null });
    });

  return (
    <Card title="Hakem değerlendirmesi">
      <div className="space-y-4">
        <p className="text-sm text-slate-600">
          Süre: <strong>{rem?.text}</strong>
        </p>
        <Field label="Değerlendirme notu" hint="Revizyon isterseniz zorunludur. Diğer hakemler notunuzu görmez.">
          <textarea className={`${inputCls} min-h-28`} value={note} onChange={(e) => setNote(e.target.value)} />
        </Field>
        <Field label="Dosya (isteğe bağlı)" asDiv>
          <FileInput file={file} onChange={setFile} />
        </Field>
        {error && <Alert>{error}</Alert>}
        <div className="grid grid-cols-2 gap-3">
          <Button variant="success" busy={busy === "approve"} onClick={() => decide("approve")}>
            Onayla
          </Button>
          <Button variant="secondary" busy={busy === "revision"} onClick={() => decide("revision")}>
            Revizyon iste
          </Button>
        </div>
      </div>
    </Card>
  );
}

/* --------------------------------- EDİTÖR -------------------------------- */

function EditorActions(props: Props) {
  const { has } = useAuth();
  const { data } = props;
  const s = data.article.status;
  const primary = has("primary_editor");
  const secondary = has("secondary_editor");
  const out: React.ReactNode[] = [];

  if ((s === "editor1_review" && primary) || (s === "editor2_review" && secondary))
    out.push(<EditorDecision key="dec" {...props} />);
  const canWithdraw =
    (s === "editor2_review" && primary) ||
    (["reviewer_assignment", "under_review"].includes(s) && (primary || secondary)) ||
    (["submit_window", "submit_expired", "submit_declared"].includes(s) && primary);
  if (canWithdraw) out.push(<WithdrawEditorApproval key="withdraw-ed" {...props} />);
  if (s === "reviewer_assignment") out.push(<AssignReviewers key="assign" {...props} />);
  if (s === "under_review") out.push(<ExtendReview key="ext" {...props} />);
  if (primary && s === "journal_revision_done") out.push(<JournalRevisionApproval key="jrev-ok" {...props} />);
  if (primary && s === "submitted") out.push(<JournalRevisionCard key="jrev" {...props} />);
  if (primary && ["submit_expired", "submit_declared", "submitted"].includes(s))
    out.push(<PrimaryStatus key="ps" {...props} />);
  if (s === "submitted") out.push(<JournalRejection key="jrej" {...props} />);
  if (s === "journal_rejected") out.push(<AfterRejection key="ar" {...props} />);
  if (!["draft", "archived"].includes(s)) out.push(<ShareWithAuthor key="share" {...props} />);

  return <>{out}</>;
}

function EditorDecision({ data, reload }: Props) {
  const { article } = data;
  const { busy, error, run } = useRunner(reload);
  const [note, setNote] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const stage = article.status === "editor1_review" ? "Birincil Editör" : "İkincil Editör";

  const decide = (approve: boolean) =>
    run(approve ? "ok" : "rev", async () => {
      if (!approve && !note.trim()) throw new Error("Revizyon notu zorunludur.");
      if (file) await uploadArticleFile(article.id, "editor_note", file);
      await rpc("editor_decide", { p_article: article.id, p_approve: approve, p_note: note || null });
    });

  return (
    <Card title={`${stage} onayı`}>
      <div className="space-y-4">
        <Field label="Not" hint="Revizyon isterseniz zorunludur; yazara iletilir.">
          <textarea className={`${inputCls} min-h-24`} value={note} onChange={(e) => setNote(e.target.value)} />
        </Field>
        <Field label="Dosya (isteğe bağlı)" asDiv>
          <FileInput file={file} onChange={setFile} />
        </Field>
        {error && <Alert>{error}</Alert>}
        <div className="grid grid-cols-2 gap-3">
          <Button variant="success" busy={busy === "ok"} onClick={() => decide(true)}>
            Onayla
          </Button>
          <Button variant="secondary" busy={busy === "rev"} onClick={() => decide(false)}>
            Revizyona gönder
          </Button>
        </div>
      </div>
    </Card>
  );
}

function WithdrawEditorApproval({ data, reload }: Props) {
  const { has } = useAuth();
  const { article } = data;
  const s = article.status;
  const { busy, error, run } = useRunner(reload);
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState("");

  const primary = has("primary_editor");
  const secondary = has("secondary_editor");

  const options: { value: string; label: string }[] = [];
  if (s === "editor2_review") {
    options.push(
      { value: "editor1_review", label: "Birincil Editör onayına geri al" },
      { value: "editor_revision", label: "Yazara editör revizyonuna gönder" },
    );
  } else if (s === "reviewer_assignment") {
    if (secondary) options.push({ value: "editor2_review", label: "İkincil Editör onayına geri al" });
    if (primary) options.push({ value: "editor1_review", label: "Birincil Editör onayına geri al" });
    options.push({ value: "editor_revision", label: "Yazara editör revizyonuna gönder" });
  } else {
    options.push(
      { value: "reviewer_assignment", label: "Hakem atamasına geri al (hakemleri değiştir)" },
      { value: "editor2_review", label: "İkincil Editör onayına geri al" },
      { value: "editor1_review", label: "Birincil Editör onayına geri al" },
      { value: "editor_revision", label: "Yazara editör revizyonuna gönder" },
    );
  }

  const [target, setTarget] = useState(options[0]?.value ?? "editor1_review");
  const activeTarget = options.some((o) => o.value === target) ? target : (options[0]?.value ?? "editor1_review");
  const title =
    s === "under_review"
      ? "Makaleyi hakem değerlendirmesinden geri çek"
      : ["submit_window", "submit_expired", "submit_declared"].includes(s)
        ? "Submit aşamasından geri çek"
        : "Onayı geri çek";

  if (!open) {
    return (
      <Button variant="secondary" className="w-full" onClick={() => setOpen(true)}>
        {title}
      </Button>
    );
  }

  return (
    <Card title={title}>
      <div className="space-y-3">
        <p className="text-xs text-slate-600">
          {["under_review", "submit_window", "submit_expired", "submit_declared"].includes(s)
            ? "Mevcut hakem atamaları ve süreler temizlenir, makale seçtiğiniz aşamaya geri alınır."
            : "Makale seçtiğiniz önceki aşamaya geri alınır."}
        </p>
        <Field label="Hedef aşama">
          <select className={inputCls} value={activeTarget} onChange={(e) => setTarget(e.target.value)}>
            {options.map((o) => (
              <option key={o.value} value={o.value}>
                {o.label}
              </option>
            ))}
          </select>
        </Field>
        <Field
          label={activeTarget === "editor_revision" ? "Revizyon notu (zorunlu)" : "Not (isteğe bağlı)"}
          hint={activeTarget === "editor_revision" ? "Yazara iletilecek düzeltme notunu yazın." : undefined}
        >
          <textarea
            className={`${inputCls} min-h-20`}
            placeholder="Geri çekme nedeni..."
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
        </Field>
        {error && <Alert>{error}</Alert>}
        <div className="flex gap-2">
          <Button
            className="flex-1"
            variant="danger"
            busy={busy === "withdraw"}
            onClick={() =>
              run("withdraw", async () => {
                if (activeTarget === "editor_revision" && !note.trim()) {
                  throw new Error("Yazara revizyona göndermek için not zorunludur.");
                }
                await rpc("editor_withdraw_approval", {
                  p_article: article.id,
                  p_note: note || null,
                  p_target: activeTarget,
                });
                setNote("");
                setOpen(false);
              })
            }
          >
            Geri çek
          </Button>
          <Button variant="ghost" onClick={() => setOpen(false)}>
            Vazgeç
          </Button>
        </div>
      </div>
    </Card>
  );
}

function AssignReviewers({ data, reload }: Props) {
  const { article, authors } = data;
  const { busy, error, run } = useRunner(reload);
  const [reviewers, setReviewers] = useState<Profile[]>([]);
  const [picked, setPicked] = useState<string[]>([]);
  const [days, setDays] = useState(article.review_days || 7);

  useEffect(() => {
    (async () => {
      const { data: r } = await sb().from("user_roles").select("user_id").eq("role", "reviewer");
      const ids = (r ?? []).map((x) => x.user_id as string);
      const blocked = new Set([article.owner_id, ...authors.map((a) => a.user_id).filter(Boolean)]);
      const list = ids.filter((i) => !blocked.has(i)).map((i) => data.people.get(i)).filter(Boolean) as Profile[];
      setReviewers(list);
      if (list.length === 3) setPicked(list.map((p) => p.id));
    })();
  }, [article.owner_id, authors, data.people]);

  const toggle = (id: string) =>
    setPicked((p) => (p.includes(id) ? p.filter((x) => x !== id) : p.length < 3 ? [...p, id] : p));

  return (
    <Card title="3 iç hakem ata">
      <div className="space-y-4">
        {reviewers.length < 3 && (
          <Alert>
            Atanabilecek en az 3 hakem gerekli (şu an {reviewers.length}). Admin panelinden Hakem rolü atayın.
          </Alert>
        )}
        <ul className="space-y-2">
          {reviewers.map((p) => (
            <li key={p.id}>
              <label className="flex cursor-pointer items-center gap-3 rounded-lg border border-slate-200 p-2.5 text-sm hover:bg-slate-50">
                <input type="checkbox" className="h-4 w-4 accent-indigo-600" checked={picked.includes(p.id)} onChange={() => toggle(p.id)} />
                <span className="font-medium text-slate-800">{p.full_name || p.email}</span>
                <span className="ml-auto truncate text-xs text-slate-500">{p.email}</span>
              </label>
            </li>
          ))}
        </ul>
        <Field label="Değerlendirme süresi (gün)">
          <input type="number" min={1} max={90} className={inputCls} value={days} onChange={(e) => setDays(Number(e.target.value))} />
        </Field>
        {error && <Alert>{error}</Alert>}
        <Button
          className="w-full"
          disabled={picked.length !== 3}
          busy={busy === "assign"}
          onClick={() => run("assign", () => rpc("assign_reviewers", { p_article: article.id, p_reviewers: picked, p_days: days }))}
        >
          Hakemleri ata ({picked.length}/3)
        </Button>
      </div>
    </Card>
  );
}

function ExtendReview({ data, reload }: Props) {
  const { busy, error, ok, run } = useRunner(reload);
  const [days, setDays] = useState(3);
  return (
    <Card title="Hakem süresini uzat">
      <div className="flex gap-3">
        <input type="number" min={1} max={90} className={inputCls} value={days} onChange={(e) => setDays(Number(e.target.value))} />
        <Button
          variant="secondary"
          busy={busy === "ext"}
          onClick={() => run("ext", () => rpc("extend_review", { p_article: data.article.id, p_days: days }), `Süre ${days} gün uzatıldı.`)}
        >
          Gün uzat
        </Button>
      </div>
      {error && <div className="mt-3"><Alert>{error}</Alert></div>}
      {ok && <div className="mt-3"><Alert kind="success">{ok}</Alert></div>}
    </Card>
  );
}

function PrimaryStatus({ data, reload }: Props) {
  const { article } = data;
  const s = article.status;
  const { busy, error, run } = useRunner(reload);
  const [journal, setJournal] = useState(article.journal_name ?? "");

  return (
    <Card title="Birincil Editör işlemleri">
      <div className="space-y-4">
        {s === "submit_expired" && (
          <Button className="w-full" busy={busy === "reopen"} onClick={() => run("reopen", () => rpc("reopen_submit_window", { p_article: article.id }))}>
            24 saatlik submit iznini yeniden aç
          </Button>
        )}
        {s === "submit_declared" && (
          <>
            <Field label="Gönderilen dergi">
              <input className={inputCls} value={journal} onChange={(e) => setJournal(e.target.value)} />
            </Field>
            <Button
              className="w-full"
              busy={busy === "sub"}
              onClick={() => run("sub", () => rpc("set_global_status", { p_article: article.id, p_status: "submitted", p_journal: journal }))}
            >
              Durumu &quot;Submitlenmiştir&quot; yap
            </Button>
          </>
        )}
        {s === "submitted" && (
          <Button
            variant="success"
            className="w-full"
            busy={busy === "acc"}
            onClick={() => {
              if (confirm("Makale 'Kabul Edilmiştir' olarak işaretlensin mi?"))
                run("acc", () => rpc("set_global_status", { p_article: article.id, p_status: "accepted" }));
            }}
          >
            Durumu &quot;Kabul Edilmiştir&quot; yap
          </Button>
        )}
        {error && <Alert>{error}</Alert>}
      </div>
    </Card>
  );
}

function JournalRevisionCard({ data, reload }: Props) {
  const { article } = data;
  const { busy, error, run } = useRunner(reload);
  const [revType, setRevType] = useState<"" | "minor" | "major">("");
  const [templates, setTemplates] = useState<File[]>([]);
  const [files, setFiles] = useState<File[]>([]);
  const [deadline, setDeadline] = useState("");
  const [note, setNote] = useState("");

  return (
    <div id="dergi-revizyonu" className="min-w-0">
      <Card title="Dergi Revizyonu (Yazara İlet)">
        <div className="min-w-0 space-y-3.5">
          <p className="text-xs leading-relaxed text-slate-600">
            Dergiden istenen revizyonları ve dergi şablonunu yazara ileterek makaleyi yeniden düzenlemeye açın. Yazar
            düzenlemeyi tamamladığında makale yeniden Birincil Editör → İkincil Editör → 3 iç hakem onayından geçer.
          </p>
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
          <Field label="Dergi şablonu (isteğe bağlı)" hint="Yazara gönderilecek dergi şablonu, yanıt mektubu şablonu vb." asDiv>
            <MultiFileInput files={templates} setFiles={setTemplates} />
          </Field>
          <Field label="Dergi hakem / revizyon dosyaları (isteğe bağlı)" asDiv>
            <MultiFileInput files={files} setFiles={setFiles} />
          </Field>
          <Field label="Revizyon son tarihi (isteğe bağlı)">
            <input type="datetime-local" className={inputCls} value={deadline} onChange={(e) => setDeadline(e.target.value)} />
          </Field>
          <Field label="Dergi revizyonu notu / istenen değişiklikler">
            <textarea
              className={`${inputCls} min-h-20`}
              placeholder="Derginin istediği düzeltmeleri veya hakem yorumlarını yazın..."
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
          </Field>
          {error && <Alert>{error}</Alert>}
          <Button
            className="w-full"
            busy={busy === "jrev"}
            onClick={() =>
              run("jrev", async () => {
                if (!note.trim() && templates.length === 0 && files.length === 0)
                  throw new Error("En az bir revizyon notu, dergi şablonu veya hakem dosyası ekleyin.");
                for (const f of templates) await uploadArticleFile(article.id, "journal_template", f);
                for (const f of files) await uploadArticleFile(article.id, "journal_file", f);
                await rpc("journal_response", {
                  p_article: article.id,
                  p_kind: "revision",
                  p_note: note || null,
                  p_deadline: deadline ? new Date(deadline).toISOString() : null,
                  p_revision_type: revType || null,
                });
              })
            }
          >
            Dergi revizyonunu yazara ilet (düzenlemeye aç)
          </Button>
        </div>
      </Card>
    </div>
  );
}

function JournalRevisionApproval({ data, reload }: Props) {
  const { article } = data;
  const { busy, error, run } = useRunner(reload);
  const [note, setNote] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const [deadline, setDeadline] = useState("");

  const decide = (approve: boolean) =>
    run(approve ? "ok" : "rev", async () => {
      if (!approve && !note.trim()) throw new Error("Tekrar revizyon için not zorunludur.");
      if (file) await uploadArticleFile(article.id, "editor_note", file);
      await rpc("journal_revision_decide", {
        p_article: article.id,
        p_approve: approve,
        p_note: note || null,
        p_deadline: !approve && deadline ? new Date(deadline).toISOString() : null,
      });
    });

  return (
    <div id="dergi-revizyonu-onay">
      <Card title="Dergi Revizyonu — Birincil Editör Onayı">
        <div className="space-y-4">
          <Alert kind="info">
            Onayladığınızda yazara <strong>24 saatlik submit izni</strong> açılır; yazar gönderim bildirimi yaptıktan sonra
            makaleyi yeniden <strong>Submitlenmiştir</strong> yapabilirsiniz.
          </Alert>
          <Field label="Not" hint="Ek düzeltme isterseniz zorunludur; yazara iletilir.">
            <textarea className={`${inputCls} min-h-24`} value={note} onChange={(e) => setNote(e.target.value)} />
          </Field>
          <Field label="Ek dosya (isteğe bağlı)" asDiv>
            <FileInput file={file} onChange={setFile} />
          </Field>
          <Field label="Yeni son tarih (tekrar revizyon istenirse, isteğe bağlı)">
            <input type="datetime-local" className={inputCls} value={deadline} onChange={(e) => setDeadline(e.target.value)} />
          </Field>
          {error && <Alert>{error}</Alert>}
          <div className="space-y-2">
            <Button variant="success" className="w-full" busy={busy === "ok"} onClick={() => decide(true)}>
              Onayla (24 saatlik submit izni aç)
            </Button>
            <Button variant="secondary" className="w-full" busy={busy === "rev"} onClick={() => decide(false)}>
              Tekrar revizyona gönder
            </Button>
          </div>
        </div>
      </Card>
    </div>
  );
}

function JournalRejection({ data, reload }: Props) {
  const { article } = data;
  const { busy, error, run } = useRunner(reload);
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState("");
  const [files, setFiles] = useState<File[]>([]);

  if (!open)
    return (
      <Button variant="secondary" className="w-full" onClick={() => setOpen(true)}>
        Dergiden red geldi
      </Button>
    );

  return (
    <Card title="Dergiden red geldi">
      <div className="space-y-4">
        <Field label="Hakem / dergi dosyaları (isteğe bağlı)" asDiv>
          <MultiFileInput files={files} setFiles={setFiles} />
        </Field>
        <Field label="Yazara not">
          <textarea className={`${inputCls} min-h-20`} value={note} onChange={(e) => setNote(e.target.value)} />
        </Field>
        {error && <Alert>{error}</Alert>}
        <div className="flex gap-3">
          <Button
            className="flex-1"
            variant="danger"
            busy={busy === "jrej"}
            onClick={() =>
              run("jrej", async () => {
                if (!confirm("Makale 'Dergiden red' olarak işaretlensin mi?")) return;
                for (const f of files) await uploadArticleFile(article.id, "journal_file", f);
                await rpc("journal_response", {
                  p_article: article.id,
                  p_kind: "rejected",
                  p_note: note || null,
                  p_deadline: null,
                  p_revision_type: null,
                });
              })
            }
          >
            Reddi yazara ilet
          </Button>
          <Button variant="ghost" onClick={() => setOpen(false)}>
            Kapat
          </Button>
        </div>
      </div>
    </Card>
  );
}

function AfterRejection({ data, reload }: Props) {
  const { article } = data;
  const { busy, error, run } = useRunner(reload);
  const [note, setNote] = useState("");
  const [files, setFiles] = useState<File[]>([]);

  const go = (action: "rework" | "archive") =>
    run(action, async () => {
      if (action === "archive" && !confirm("Makale arşivlensin mi?")) return;
      for (const f of files) await uploadArticleFile(article.id, "journal_file", f);
      await rpc("after_rejection", { p_article: article.id, p_action: action, p_note: note || null });
    });

  return (
    <Card title="Red sonrası karar">
      <div className="space-y-4">
        <Field label="Dosyalar (isteğe bağlı)" asDiv>
          <MultiFileInput files={files} setFiles={setFiles} />
        </Field>
        <Field label="Not">
          <textarea className={`${inputCls} min-h-20`} value={note} onChange={(e) => setNote(e.target.value)} />
        </Field>
        {error && <Alert>{error}</Alert>}
        <div className="grid grid-cols-2 gap-3">
          <Button busy={busy === "rework"} onClick={() => go("rework")}>
            Yeni dergi için düzenle
          </Button>
          <Button variant="secondary" busy={busy === "archive"} onClick={() => go("archive")}>
            Arşivle
          </Button>
        </div>
      </div>
    </Card>
  );
}

function ShareWithAuthor({ data, reload }: Props) {
  const { article } = data;
  const { busy, error, ok, run } = useRunner(reload);
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState("");
  const [files, setFiles] = useState<File[]>([]);

  if (!open)
    return (
      <Button variant="secondary" className="w-full" onClick={() => setOpen(true)}>
        Yazara dosya / not ilet
      </Button>
    );

  return (
    <Card title="Yazara dosya / not ilet">
      <div className="min-w-0 space-y-4">
        <MultiFileInput files={files} setFiles={setFiles} />
        <textarea className={`${inputCls} min-h-20`} placeholder="Not" value={note} onChange={(e) => setNote(e.target.value)} />
        {error && <Alert>{error}</Alert>}
        {ok && <Alert kind="success">{ok}</Alert>}
        <div className="flex gap-3">
          <Button
            className="flex-1"
            busy={busy === "share"}
            onClick={() =>
              run(
                "share",
                async () => {
                  if (!note.trim() && files.length === 0) throw new Error("Not veya dosya ekleyin.");
                  for (const f of files) await uploadArticleFile(article.id, "editor_note", f);
                  await rpc("editor_share", { p_article: article.id, p_note: note || null });
                  setNote("");
                  setFiles([]);
                },
                "Yazara iletildi.",
              )
            }
          >
            İlet
          </Button>
          <Button variant="ghost" onClick={() => setOpen(false)}>
            Kapat
          </Button>
        </div>
      </div>
    </Card>
  );
}

/* ------------------------------- DÜZENLEME ------------------------------- */

function EditArticle({ data, reload }: Props) {
  const { user } = useAuth();
  const { article, authors } = data;
  const people = usePeople();
  const { busy, error, ok, run } = useRunner(reload);
  const [open, setOpen] = useState(false);
  const [title, setTitle] = useState(article.title);
  const [abstract, setAbstract] = useState(article.abstract);
  const [slots, setSlots] = useState<AuthorSlot[]>(() => slotsFromAuthors(authors));
  const [pdf, setPdf] = useState<File | null>(null);
  const [extraFiles, setExtraFiles] = useState<TaggedFile[]>([]);
  const [journal, setJournal] = useState<Journal>(() => journalFromArticle(article));

  function start() {
    setJournal(journalFromArticle(article));
    setTitle(article.title);
    setAbstract(article.abstract);
    setSlots(slotsFromAuthors(authors));
    setPdf(null);
    setExtraFiles([]);
    setOpen(true);
  }

  if (!open)
    return (
      <div className="space-y-2">
        {ok && <Alert kind="success">{ok}</Alert>}
        <Button variant="secondary" className="w-full" onClick={start}>
          {article.status === "journal_revision"
            ? "Makaleyi düzenle (bilgiler, PDF ve çoklu ek dosya)"
            : "Makaleyi düzenle (başlık, abstract, yazarlar, dergi, PDF)"}
        </Button>
      </div>
    );

  return (
    <Card title="Makaleyi düzenle">
      <div className="min-w-0 space-y-4">
        {article.status === "editor1_review" && (
          <Alert kind="info">Birincil Editör onaylayana kadar düzenleyebilirsiniz. Değişiklik editöre bildirilir.</Alert>
        )}
        <Field label="Başlık">
          <input className={inputCls} value={title} onChange={(e) => setTitle(e.target.value)} />
        </Field>
        <Field label="Abstract">
          <textarea className={`${inputCls} min-h-32`} value={abstract} onChange={(e) => setAbstract(e.target.value)} />
        </Field>
        <div>
          <div className="mb-2 text-sm font-medium text-slate-700">Yazarlar</div>
          <AuthorsEditor slots={slots} setSlots={setSlots} people={people} meId={user?.id} compact />
        </div>
        <div>
          <div className="mb-2 text-sm font-medium text-slate-700">Hedef dergi</div>
          <JournalFields value={journal} onChange={setJournal} />
        </div>
        <Field label="Yeni PDF (isteğe bağlı)" asDiv>
          <FileInput file={pdf} onChange={setPdf} accept="application/pdf,.pdf" />
        </Field>
        <Field
          asDiv
          label="Ek dosyalar (isteğe bağlı — sayı sınırı yok)"
          hint="Önce dosya türünü belirleyip ardından dosyayı ekleyin; dilediğiniz kadar dosya yükleyebilirsiniz."
        >
          <TaggedFileUploader items={extraFiles} setItems={setExtraFiles} />
        </Field>
        {error && <Alert>{error}</Alert>}
        <div className="flex gap-3">
          <Button
            className="flex-1"
            busy={busy === "save"}
            onClick={() =>
              run(
                "save",
                async () => {
                  const rows = slotsToRows(slots, people);
                  if (typeof rows === "string") throw new Error(rows);
                  const jErr = journalError(journal);
                  if (jErr) throw new Error(jErr);
                  if (pdf && !pdf.name.toLowerCase().endsWith(".pdf")) throw new Error("Makale dosyası PDF olmalıdır.");
                  if (pdf) await uploadArticleFile(article.id, "manuscript", pdf);
                  for (const item of extraFiles) {
                    await uploadArticleFile(article.id, "response", item.file, `[${item.label}] ${item.file.name}`);
                  }
                  await rpc("update_article", {
                    p_article: article.id,
                    p_title: title,
                    p_abstract: abstract,
                    p_authors: rows,
                    p_pdf_changed: !!pdf || extraFiles.length > 0,
                  });
                  await rpc("set_article_journal", journalRpcArgs(article.id, journal));
                  setExtraFiles([]);
                  setOpen(false);
                },
                "Makale güncellendi.",
              )
            }
          >
            Kaydet
          </Button>
          <Button variant="ghost" onClick={() => setOpen(false)}>
            Vazgeç
          </Button>
        </div>
      </div>
    </Card>
  );
}

/* --------------------------------- SİLME --------------------------------- */

function DeleteArticle({ data }: Props) {
  const router = useRouter();
  const { article } = data;
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function del() {
    if (!confirm(`"${article.title}" makalesi, tüm dosyaları ve süreç geçmişiyle birlikte KALICI olarak silinecek. Bu işlem geri alınamaz. Devam edilsin mi?`))
      return;
    if (prompt('Onaylamak için "SİL" yazın:')?.trim().toLocaleUpperCase("tr") !== "SİL") return;
    setBusy(true);
    setError("");
    try {
      await rpc("delete_article", { p_article: article.id, p_reason: null });
      await removeArticleFolder(article.id).catch(() => {});
      window.dispatchEvent(new Event("noron:refresh"));
      router.replace("/");
    } catch (e) {
      setError(errMsg(e));
      setBusy(false);
    }
  }

  return (
    <div className="space-y-2">
      {error && <Alert>{error}</Alert>}
      <Button variant="danger" className="w-full" busy={busy} onClick={del}>
        Makaleyi kalıcı olarak sil
      </Button>
    </div>
  );
}
