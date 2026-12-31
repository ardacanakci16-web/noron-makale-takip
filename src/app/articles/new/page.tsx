"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { AuthorsEditor, newSlot, slotsToRows, usePeople, type AuthorSlot } from "@/components/AuthorsEditor";
import { Alert, Button, Card, Field, FileInput, TaggedFileUploader, inputCls, type TaggedFile } from "@/components/ui";
import { errMsg, sb, uploadArticleFile } from "@/lib/supabase";
import { JournalFields, emptyJournal, journalError, journalRpcArgs, type Journal } from "@/components/JournalFields";
import { UploadChecklist, checkedKeys, checklistDone, type Checks } from "@/components/UploadChecklist";

export default function NewArticlePage() {
  const { user } = useAuth();
  const router = useRouter();
  const people = usePeople();
  const [title, setTitle] = useState("");
  const [abstract, setAbstract] = useState("");
  const [authors, setAuthors] = useState<AuthorSlot[]>(() => [newSlot()]);
  const [pdf, setPdf] = useState<File | null>(null);
  const [extraFiles, setExtraFiles] = useState<TaggedFile[]>([]);
  const [journal, setJournal] = useState<Journal>(emptyJournal);
  const [checks, setChecks] = useState<Checks>({});
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    if (user) setAuthors((a) => (a.length === 1 && !a[0].user_id && a[0].mode === "user" ? [{ ...a[0], user_id: user.id }] : a));
  }, [user]);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    const jErr = journalError(journal);
    if (jErr) return setError(jErr);
    if (!checklistDone(checks)) return setError("Kontrol listesindeki tüm maddeleri işaretleyin.");
    if (!pdf) return setError("Derlenmiş PDF dosyasını yükleyin.");
    if (pdf.type !== "application/pdf" && !pdf.name.toLowerCase().endsWith(".pdf")) return setError("Yalnızca PDF yüklenebilir.");
    const list = slotsToRows(authors, people);
    if (typeof list === "string") return setError(list);

    setBusy(true);
    setProgress("");
    let articleId: string | null = null;
    try {
      const { data, error } = await sb().rpc("create_article", { p_title: title, p_abstract: abstract, p_authors: list });
      if (error) throw error;
      articleId = data as string;
      const { error: ej } = await sb().rpc("set_article_journal", journalRpcArgs(articleId, journal));
      if (ej) throw ej;

      const totalFiles = 1 + extraFiles.length;
      setProgress(totalFiles > 1 ? `Dosyalar yükleniyor (1/${totalFiles})…` : "PDF yükleniyor…");
      await uploadArticleFile(articleId, "manuscript", pdf);

      for (let i = 0; i < extraFiles.length; i++) {
        const item = extraFiles[i];
        setProgress(`Dosyalar yükleniyor (${i + 2}/${totalFiles})…`);
        await uploadArticleFile(articleId, "response", item.file, `[${item.label}] ${item.file.name}`);
      }

      setProgress("Gönderiliyor…");
      const { error: e2 } = await sb().rpc("author_submit", { p_article: articleId, p_note: null, p_checklist: checkedKeys(checks) });
      if (e2) throw e2;
      router.push(`/articles/${articleId}`);
    } catch (e) {
      setBusy(false);
      setProgress("");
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
          Gönderdiğiniz makale önce Birincil Editörün, ardından İkincil Editörün onayına gider. Birincil Editör onaylayana kadar
          makaleyi düzenleyebilirsiniz.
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
          <AuthorsEditor slots={authors} setSlots={setAuthors} people={people} meId={user?.id} />
        </Card>

        <Card title="Hedef dergi">
          <JournalFields value={journal} onChange={setJournal} />
        </Card>

        <Card title="Makale ve ek dosyalar">
          <div className="space-y-5">
            <Field asDiv label="Derlenmiş Makale PDF'i *" hint="Dosya başına en fazla 50 MB.">
              <FileInput file={pdf} onChange={setPdf} accept="application/pdf,.pdf" />
            </Field>
            <Field
              asDiv
              label="Ek dosyalar (isteğe bağlı — sayı sınırı yok)"
              hint="Kapak mektubu, şekiller, ek materyal, kaynak dosyalar (LaTeX/Word/ZIP), benzerlik raporu vb. dilediğiniz kadar dosya ekleyebilirsiniz."
            >
              <TaggedFileUploader items={extraFiles} setItems={setExtraFiles} />
            </Field>
          </div>
        </Card>

        <Card title="Gönderim öncesi kontrol listesi">
          <UploadChecklist checks={checks} setChecks={setChecks} />
        </Card>

        {error && <Alert>{error}</Alert>}
        <div className="flex items-center justify-end gap-3">
          {progress && <span className="text-xs font-medium text-indigo-700">{progress}</span>}
          <Button type="button" variant="secondary" onClick={() => router.back()}>
            Vazgeç
          </Button>
          <Button type="submit" busy={busy} disabled={!checklistDone(checks)}>
            Gönder
          </Button>
        </div>
      </form>
    </div>
  );
}
