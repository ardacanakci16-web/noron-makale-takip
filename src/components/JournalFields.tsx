"use client";

import { Field, inputCls } from "./ui";
import { QUARTILES } from "@/lib/constants";
import type { Article } from "@/lib/types";

export type Journal = { name: string; publisher: string; quartile: string; indexes: string; url: string };

export const emptyJournal = (): Journal => ({ name: "", publisher: "", quartile: "", indexes: "", url: "" });

export const journalFromArticle = (a: Article): Journal => ({
  name: a.journal_name ?? "",
  publisher: a.journal_publisher ?? "",
  quartile: a.journal_quartile ?? "",
  indexes: a.journal_indexes ?? "",
  url: a.journal_url ?? "",
});

export const journalRpcArgs = (articleId: string, j: Journal) => ({
  p_article: articleId,
  p_name: j.name,
  p_publisher: j.publisher,
  p_quartile: j.quartile,
  p_indexes: j.indexes,
  p_url: j.url,
});

export function journalError(j: Journal) {
  if (!j.name.trim()) return "Hedef dergi adını giriniz.";
  if (j.url.trim() && !/^https?:\/\//i.test(j.url.trim())) return "Dergi linki http:// ya da https:// ile başlamalıdır.";
  return null;
}

/** Hedef dergi bilgileri formu */
export function JournalFields({ value, onChange }: { value: Journal; onChange: (j: Journal) => void }) {
  const set = (k: keyof Journal) => (e: React.ChangeEvent<HTMLInputElement>) => onChange({ ...value, [k]: e.target.value });
  return (
    <div className="grid gap-4 sm:grid-cols-2">
      <div className="sm:col-span-2">
        <Field label="Dergi adı *">
          <input className={inputCls} value={value.name} onChange={set("name")} placeholder="Ör. Ocean Engineering" />
        </Field>
      </div>
      <Field label="Yayıncı">
        <input className={inputCls} value={value.publisher} onChange={set("publisher")} placeholder="Ör. Elsevier" />
      </Field>
      <Field label="Q değeri">
        <input className={inputCls} value={value.quartile} onChange={set("quartile")} list="quartile-list" placeholder="Ör. Q1" />
        <datalist id="quartile-list">
          {QUARTILES.map((q) => (
            <option key={q} value={q} />
          ))}
        </datalist>
      </Field>
      <Field label="İndeksler">
        <input className={inputCls} value={value.indexes} onChange={set("indexes")} placeholder="Ör. SCIE, Scopus" />
      </Field>
      <Field label="Dergi / şablon linki">
        <input className={inputCls} value={value.url} onChange={set("url")} placeholder="https://…" />
      </Field>
    </div>
  );
}
