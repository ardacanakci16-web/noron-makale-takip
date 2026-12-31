"use client";

import { useEffect, useState } from "react";
import { STATUS_INFO, TONE_CLASSES, safeHttpUrl } from "@/lib/constants";
import type { Status } from "@/lib/types";

export function StatusBadge({ status }: { status: Status }) {
  const info = STATUS_INFO[status];
  return (
    <span
      className={`inline-flex items-center whitespace-nowrap rounded-full px-2.5 py-0.5 text-xs font-medium ring-1 ring-inset ${TONE_CLASSES[info.tone]}`}
    >
      {info.label}
    </span>
  );
}

export function Card({ title, children, actions }: { title?: React.ReactNode; children: React.ReactNode; actions?: React.ReactNode }) {
  return (
    <section className="min-w-0 overflow-hidden rounded-xl border border-slate-200 bg-surface shadow-sm">
      {title && (
        <header className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-100 px-5 py-3">
          <h2 className="min-w-0 text-sm font-semibold text-slate-800">{title}</h2>
          {actions}
        </header>
      )}
      <div className="min-w-0 p-5">{children}</div>
    </section>
  );
}

type BtnProps = React.ButtonHTMLAttributes<HTMLButtonElement> & {
  variant?: "primary" | "secondary" | "danger" | "success" | "ghost";
  busy?: boolean;
};

export function Button({ variant = "primary", busy, className = "", children, disabled, ...rest }: BtnProps) {
  const styles = {
    primary: "bg-indigo-600 text-white hover:brightness-90",
    secondary: "bg-surface text-slate-700 ring-1 ring-inset ring-slate-300 hover:bg-slate-50",
    danger: "bg-rose-600 text-white hover:brightness-90",
    success: "bg-emerald-600 text-white hover:brightness-90",
    ghost: "text-slate-600 hover:bg-slate-100",
  }[variant];
  return (
    <button
      {...rest}
      disabled={disabled || busy}
      className={`inline-flex items-center justify-center gap-2 rounded-lg px-3.5 py-2 text-sm font-medium transition disabled:cursor-not-allowed disabled:opacity-50 ${styles} ${className}`}
    >
      {busy && <span className="h-3.5 w-3.5 animate-spin rounded-full border-2 border-current border-t-transparent" />}
      {children}
    </button>
  );
}

export const inputCls =
  "w-full min-w-0 max-w-full rounded-lg border border-slate-300 bg-surface px-3 py-2 text-sm text-slate-900 shadow-sm outline-none focus:border-indigo-500 focus:ring-2 focus:ring-indigo-200";

export function Field({
  label,
  hint,
  asDiv,
  children,
}: {
  label: string;
  hint?: string;
  asDiv?: boolean;
  children: React.ReactNode;
}) {
  const Tag = asDiv ? "div" : "label";
  return (
    <Tag className="block min-w-0 space-y-1.5">
      <span className="block text-sm font-medium text-slate-700">{label}</span>
      {children}
      {hint && <span className="block text-xs text-slate-500">{hint}</span>}
    </Tag>
  );
}

export function Alert({ kind = "error", children }: { kind?: "error" | "success" | "info"; children: React.ReactNode }) {
  const cls = {
    error: "bg-rose-50 text-rose-800 ring-rose-200",
    success: "bg-emerald-50 text-emerald-800 ring-emerald-200",
    info: "bg-sky-50 text-sky-800 ring-sky-200",
  }[kind];
  return <div className={`rounded-lg px-4 py-3 text-sm ring-1 ring-inset ${cls}`}>{children}</div>;
}

export function Spinner() {
  return (
    <div className="flex justify-center py-16">
      <span className="h-6 w-6 animate-spin rounded-full border-2 border-indigo-600 border-t-transparent" />
    </div>
  );
}

export function FileInput({ onChange, accept, file }: { onChange: (f: File | null) => void; accept?: string; file: File | null }) {
  return (
    <div className="flex min-w-0 items-center gap-3">
      <label className="shrink-0 cursor-pointer rounded-lg bg-surface px-3 py-2 text-sm font-medium text-slate-700 ring-1 ring-inset ring-slate-300 hover:bg-slate-50">
        Dosya seç
        <input
          type="file"
          className="hidden"
          accept={accept}
          onChange={(e) => {
            onChange(e.target.files?.[0] ?? null);
            e.target.value = "";
          }}
        />
      </label>
      <span className="min-w-0 flex-1 truncate text-sm text-slate-500" title={file?.name}>
        {file ? file.name : "Dosya seçilmedi"}
      </span>
    </div>
  );
}

export function MultiFileInput({
  files,
  setFiles,
  accept,
  buttonLabel = "Dosya ekle",
}: {
  files: File[];
  setFiles: (f: File[]) => void;
  accept?: string;
  buttonLabel?: string;
}) {
  return (
    <div className="min-w-0 space-y-2">
      <div className="flex flex-wrap items-center gap-2">
        <label className="inline-block shrink-0 cursor-pointer rounded-lg bg-surface px-3 py-2 text-sm font-medium text-slate-700 ring-1 ring-inset ring-slate-300 hover:bg-slate-50">
          {buttonLabel}
          <input
            type="file"
            multiple
            accept={accept}
            className="hidden"
            onChange={(e) => {
              const added = Array.from(e.target.files ?? []);
              if (added.length) setFiles([...files, ...added]);
              e.target.value = "";
            }}
          />
        </label>
        {files.length > 0 && <span className="text-xs text-slate-500">{files.length} dosya seçildi</span>}
      </div>
      {files.length > 0 && (
        <ul className="max-h-36 space-y-1 overflow-y-auto text-sm text-slate-600">
          {files.map((f, i) => (
            <li key={`${f.name}-${i}`} className="flex min-w-0 items-center justify-between gap-2 rounded-md bg-slate-50 px-2.5 py-1.5">
              <span className="min-w-0 flex-1 truncate text-xs text-slate-700" title={f.name}>
                {f.name}
              </span>
              <button
                type="button"
                className="shrink-0 text-xs font-medium text-rose-700 hover:underline"
                onClick={() => setFiles(files.filter((_, j) => j !== i))}
              >
                kaldır
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

export type TaggedFile = { label: string; file: File };

const REVISION_FILE_CATEGORIES = [
  "Kapak Mektubu",
  "Yanıt Mektubu",
  "İşaretli Kopya (Tracked Changes)",
  "Revizyon Tablosu",
  "Şekiller / Tablolar",
  "Ek Materyal",
  "Kaynak Dosya (LaTeX / Word / ZIP)",
  "Benzerlik Raporu",
  "Etik Kurul / İzin Belgesi",
  "Ek Dosya",
  "Diğer",
] as const;

/** Önce dosya türünü/etiketini seçtirir, ardından o türe ait 1 veya daha fazla dosya ekletir */
export function TaggedFileUploader({
  items,
  setItems,
}: {
  items: TaggedFile[];
  setItems: (next: TaggedFile[]) => void;
}) {
  const [category, setCategory] = useState("");
  const [customLabel, setCustomLabel] = useState("");

  const effectiveLabel = category === "Diğer" ? customLabel.trim() : category;
  const ready = effectiveLabel.length > 0;

  return (
    <div className="min-w-0 space-y-2.5 rounded-lg border border-slate-200 bg-slate-50/60 p-3">
      <div className="space-y-2">
        <select
          className={inputCls}
          value={category}
          onChange={(e) => {
            setCategory(e.target.value);
            if (e.target.value !== "Diğer") setCustomLabel("");
          }}
        >
          <option value="">1. Önce dosya türünü seçin…</option>
          {REVISION_FILE_CATEGORIES.map((c) => (
            <option key={c} value={c}>
              {c}
            </option>
          ))}
        </select>

        {category === "Diğer" && (
          <input
            className={inputCls}
            placeholder="Dosya türünü yazın (ör. Hakem 2 ek grafiği)"
            value={customLabel}
            onChange={(e) => setCustomLabel(e.target.value)}
            maxLength={60}
          />
        )}

        <div className="flex flex-wrap items-center gap-2">
          <label
            className={`inline-block shrink-0 rounded-lg px-3 py-2 text-xs font-medium ring-1 ring-inset ${
              ready
                ? "cursor-pointer bg-surface text-indigo-700 ring-indigo-300 hover:bg-indigo-50"
                : "cursor-not-allowed bg-slate-100 text-slate-400 ring-slate-200"
            }`}
          >
            2. Dosyayı seç ve ekle
            <input
              type="file"
              multiple
              disabled={!ready}
              className="hidden"
              onChange={(e) => {
                const picked = Array.from(e.target.files ?? []);
                if (picked.length && ready) {
                  setItems([...items, ...picked.map((file) => ({ label: effectiveLabel, file }))]);
                  setCategory("");
                  setCustomLabel("");
                }
                e.target.value = "";
              }}
            />
          </label>
          <span className="text-xs text-slate-500">
            {ready ? `"${effectiveLabel}" olarak eklenecek` : "Önce yukarıdan dosya türünü belirleyin"}
          </span>
        </div>
      </div>

      {items.length > 0 && (
        <div className="border-t border-slate-200 pt-2">
          <div className="mb-1.5 text-xs font-medium text-slate-600">{items.length} dosya eklendi</div>
          <ul className="max-h-52 space-y-1.5 overflow-y-auto">
            {items.map((it, i) => (
              <li
                key={`${it.label}-${it.file.name}-${i}`}
                className="flex min-w-0 items-center justify-between gap-2 rounded-md bg-surface px-2.5 py-1.5 ring-1 ring-inset ring-slate-200"
              >
                <div className="min-w-0 flex-1">
                  <span className="mr-1.5 inline-block rounded bg-indigo-50 px-1.5 py-0.5 text-[11px] font-medium text-indigo-700">
                    {it.label}
                  </span>
                  <span className="truncate align-middle text-xs text-slate-700" title={it.file.name}>
                    {it.file.name}
                  </span>
                </div>
                <button
                  type="button"
                  className="shrink-0 text-xs font-medium text-rose-700 hover:underline"
                  onClick={() => setItems(items.filter((_, j) => j !== i))}
                >
                  kaldır
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}

/** Uzun bağlantıları taşmadan satır kırar ve güvenli http(s) linkleri tıklanabilir yapar */
export function LinkifiedText({ text, className = "" }: { text: string; className?: string }) {
  const parts = text.split(/(https?:\/\/[^\s<>"'`]+)/gi);
  return (
    <p className={`whitespace-pre-line [overflow-wrap:anywhere] ${className}`}>
      {parts.map((part, i) => {
        if (!/^https?:\/\//i.test(part)) return <span key={i}>{part}</span>;
        const match = part.match(/^(.*?)([.,;:!?)\]]*)$/);
        const rawUrl = match?.[1] ?? part;
        const trail = match?.[2] ?? "";
        const href = safeHttpUrl(rawUrl);
        if (!href) return <span key={i}>{part}</span>;
        return (
          <span key={i}>
            <a
              href={href}
              target="_blank"
              rel="noopener noreferrer"
              className="break-all text-indigo-700 underline hover:brightness-90"
            >
              {rawUrl}
            </a>
            {trail}
          </span>
        );
      })}
    </p>
  );
}

/** Her 30 saniyede güncellenen "şimdi" zamanı (geri sayımlar için) */
export function useNow(intervalMs = 30000) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), intervalMs);
    return () => clearInterval(t);
  }, [intervalMs]);
  return now;
}
