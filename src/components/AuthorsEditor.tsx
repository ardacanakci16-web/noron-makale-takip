"use client";

import { useEffect, useState } from "react";
import { Button, inputCls } from "./ui";
import { sb } from "@/lib/supabase";
import type { ArticleAuthor, Profile } from "@/lib/types";

export type AuthorSlot = { key: number; mode: "user" | "external"; user_id: string; name: string };
export type AuthorRow = { position: number; user_id: string | null; name: string };

let slotKey = 0;
export const newSlot = (mode: AuthorSlot["mode"] = "user", user_id = "", name = ""): AuthorSlot => ({
  key: ++slotKey,
  mode,
  user_id,
  name,
});

export function slotsFromAuthors(authors: ArticleAuthor[]): AuthorSlot[] {
  const s = [...authors]
    .sort((a, b) => a.position - b.position)
    .map((a) => (a.user_id ? newSlot("user", a.user_id) : newSlot("external", "", a.name)));
  return s.length ? s : [newSlot()];
}

export function usePeople() {
  const [people, setPeople] = useState<Profile[]>([]);
  useEffect(() => {
    sb()
      .from("profiles")
      .select("id,email,full_name")
      .order("full_name")
      .then(({ data }) => setPeople(data ?? []));
  }, []);
  return people;
}

/** Slotları RPC'nin beklediği listeye çevirir; hata varsa mesaj döner */
export function slotsToRows(slots: AuthorSlot[], people: Profile[]): AuthorRow[] | string {
  const list: AuthorRow[] = [];
  for (let i = 0; i < slots.length; i++) {
    const s = slots[i];
    if (s.mode === "user") {
      const p = people.find((x) => x.id === s.user_id);
      if (!p) return `${i + 1}. yazar için bir kişi seçin.`;
      list.push({ position: i + 1, user_id: p.id, name: p.full_name || p.email });
    } else {
      if (!s.name.trim()) return `${i + 1}. yazarın adını girin.`;
      list.push({ position: i + 1, user_id: null, name: s.name.trim() });
    }
  }
  if (list.length === 0) return "En az bir yazar ekleyin.";
  const ids = list.map((a) => a.user_id).filter(Boolean);
  if (new Set(ids).size !== ids.length) return "Aynı kişi birden fazla yazar sırasına eklenemez.";
  return list;
}

export function AuthorsEditor({
  slots,
  setSlots,
  people,
  meId,
  compact,
}: {
  slots: AuthorSlot[];
  setSlots: React.Dispatch<React.SetStateAction<AuthorSlot[]>>;
  people: Profile[];
  meId?: string;
  compact?: boolean;
}) {
  const setSlot = (i: number, patch: Partial<AuthorSlot>) =>
    setSlots((a) => a.map((s, j) => (j === i ? { ...s, ...patch } : s)));
  const move = (i: number, d: -1 | 1) =>
    setSlots((a) => {
      const j = i + d;
      if (j < 0 || j >= a.length) return a;
      const b = [...a];
      [b[i], b[j]] = [b[j], b[i]];
      return b;
    });
  const remove = (i: number) => setSlots((a) => (a.length > 1 ? a.filter((_, j) => j !== i) : a));

  return (
    <div className="min-w-0 space-y-4">
      {slots.map((s, i) => (
        <div
          key={s.key}
          className={
            compact
              ? "space-y-2 rounded-lg border border-slate-200 p-2.5"
              : "grid gap-3 sm:grid-cols-[80px_170px_minmax(0,1fr)_auto] sm:items-center"
          }
        >
          <div className={compact ? "flex items-center justify-between gap-2" : "contents"}>
            <span className="text-sm font-medium text-slate-700">{i + 1}. yazar</span>
            {compact && (
              <div className="flex gap-1">
                <IconBtn label="Yukarı taşı" disabled={i === 0} onClick={() => move(i, -1)}>
                  ↑
                </IconBtn>
                <IconBtn label="Aşağı taşı" disabled={i === slots.length - 1} onClick={() => move(i, 1)}>
                  ↓
                </IconBtn>
                <IconBtn label="Yazarı çıkar" disabled={slots.length === 1} onClick={() => remove(i)} danger>
                  ✕
                </IconBtn>
              </div>
            )}
          </div>
          <select className={inputCls} value={s.mode} onChange={(e) => setSlot(i, { mode: e.target.value as AuthorSlot["mode"] })}>
            <option value="user">Sistemde kayıtlı</option>
            <option value="external">Kayıtlı değil</option>
          </select>
          {s.mode === "user" ? (
            <select className={inputCls} value={s.user_id} onChange={(e) => setSlot(i, { user_id: e.target.value })}>
              <option value="">Kişi seçin…</option>
              {people.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.full_name || p.email} {p.id === meId ? "(siz)" : ""}
                </option>
              ))}
            </select>
          ) : (
            <input className={inputCls} placeholder="Ad Soyad" value={s.name} onChange={(e) => setSlot(i, { name: e.target.value })} />
          )}
          {!compact && (
            <div className="flex gap-1">
              <IconBtn label="Yukarı taşı" disabled={i === 0} onClick={() => move(i, -1)}>
                ↑
              </IconBtn>
              <IconBtn label="Aşağı taşı" disabled={i === slots.length - 1} onClick={() => move(i, 1)}>
                ↓
              </IconBtn>
              <IconBtn label="Yazarı çıkar" disabled={slots.length === 1} onClick={() => remove(i)} danger>
                ✕
              </IconBtn>
            </div>
          )}
        </div>
      ))}
      <Button type="button" variant="secondary" onClick={() => setSlots((a) => [...a, newSlot()])}>
        + Yazar ekle
      </Button>
      <p className="text-xs text-slate-500">Sistemde kayıtlı yazarlar makaleyi kendi ana ekranlarında görür ve bildirim alır.</p>
    </div>
  );
}

function IconBtn({
  label,
  onClick,
  disabled,
  danger,
  children,
}: {
  label: string;
  onClick: () => void;
  disabled?: boolean;
  danger?: boolean;
  children: React.ReactNode;
}) {
  return (
    <button
      type="button"
      title={label}
      aria-label={label}
      onClick={onClick}
      disabled={disabled}
      className={`grid h-9 w-9 place-items-center rounded-lg text-sm ring-1 ring-inset ring-slate-300 disabled:opacity-30 ${
        danger ? "text-rose-700 hover:bg-rose-50" : "text-slate-600 hover:bg-slate-100"
      }`}
    >
      {children}
    </button>
  );
}
