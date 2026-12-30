"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { Alert, Button, Card, Field, Spinner, inputCls } from "./ui";
import { errMsg, sb } from "@/lib/supabase";

export type FieldDef<T> = {
  key: keyof T & string;
  label: string;
  type?: "text" | "date" | "select" | "textarea";
  options?: string[];
  /** select dışındaki alanlarda öneri listesi */
  suggestions?: string[];
  required?: boolean;
  placeholder?: string;
  /** tabloda gösterilmez, yalnızca formda */
  formOnly?: boolean;
  /** tablo hücresinin özel görünümü */
  render?: (row: T) => React.ReactNode;
  cellClass?: string;
  /** geniş ekrandaki sütun genişliği (ör. "w-[30%]") */
  width?: string;
};

type Row = { id: string };

/**
 * Supabase tablosundaki kayıtları listeleyen; editörlerin ekleyip düzenleyip
 * silebildiği ortak tablo. Yazma yetkisi veritabanında (RLS) da denetlenir.
 */
export function RecordManager<T extends Row>({
  table,
  fields,
  canEdit,
  orderBy,
  ascending = true,
  nullsFirst = false,
  itemLabel,
  searchKeys,
  filter,
  extraActions,
  reloadKey,
}: {
  table: string;
  fields: FieldDef<T>[];
  canEdit: boolean;
  orderBy: keyof T & string;
  ascending?: boolean;
  nullsFirst?: boolean;
  itemLabel: string;
  searchKeys: (keyof T & string)[];
  /** ek filtre (ör. durum) */
  filter?: { key: keyof T & string; label: string; options: string[] };
  /** her satıra ek işlem düğmeleri */
  extraActions?: (row: T) => React.ReactNode;
  /** dışarıdan tabloyu yenilemek için sayaç */
  reloadKey?: number;
}) {
  const [rows, setRows] = useState<T[] | null>(null);
  const [error, setError] = useState("");
  const [q, setQ] = useState("");
  const [f, setF] = useState("");
  const [editing, setEditing] = useState<Partial<T> | null>(null);
  const [busy, setBusy] = useState(false);
  const [formErr, setFormErr] = useState("");

  const load = useCallback(async () => {
    const { data, error } = await sb()
      .from(table)
      .select("*")
      .order(orderBy, { ascending, nullsFirst })
      .order("created_at", { ascending: false });
    if (error) setError(errMsg(error));
    else setRows(data as T[]);
  }, [table, orderBy, ascending, nullsFirst]);

  useEffect(() => {
    load();
  }, [load, reloadKey]);

  const visible = useMemo(() => {
    const needle = q.trim().toLocaleLowerCase("tr");
    return (rows ?? []).filter(
      (r) =>
        (!f || filter == null || String(r[filter.key] ?? "") === f) &&
        (!needle || searchKeys.some((k) => String(r[k] ?? "").toLocaleLowerCase("tr").includes(needle))),
    );
  }, [rows, q, f, filter, searchKeys]);

  async function save() {
    if (!editing) return;
    setFormErr("");
    for (const fd of fields) {
      if (fd.required && !String(editing[fd.key] ?? "").trim()) return setFormErr(`${fd.label} boş bırakılamaz.`);
    }
    const payload: Record<string, unknown> = {};
    for (const fd of fields) {
      const v = editing[fd.key];
      payload[fd.key] = typeof v === "string" ? v.trim() || null : (v ?? null);
    }
    setBusy(true);
    try {
      const res = editing.id
        ? await sb().from(table).update({ ...payload, updated_at: new Date().toISOString() }).eq("id", editing.id).select("id")
        : await sb().from(table).insert(payload).select("id");
      if (res.error) throw res.error;
      if (!res.data?.length) throw new Error("Kaydetme yetkiniz yok.");
      setEditing(null);
      await load();
    } catch (e) {
      setFormErr(errMsg(e));
    } finally {
      setBusy(false);
    }
  }

  async function remove(row: T) {
    const name = String(row[searchKeys[0]] ?? "");
    if (!confirm(`"${name}" kaydı silinecek. Emin misiniz?`)) return;
    const { error } = await sb().from(table).delete().eq("id", row.id);
    if (error) setError(errMsg(error));
    else await load();
  }

  const cols = fields.filter((fd) => !fd.formOnly);

  const cell = (c: FieldDef<T>, r: T) =>
    c.render ? c.render(r) : String(r[c.key] ?? "") || <span className="text-slate-400">—</span>;

  function edit(r: T) {
    setFormErr("");
    setEditing(r);
    // Form listenin üstünde açılır; aşağıdaki bir kayıttan tıklanınca görünür olsun
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  const actions = (r: T) => (
    <>
      {extraActions?.(r)}
      <button className="text-indigo-700 hover:underline" onClick={() => edit(r)}>
        Düzenle
      </button>
      <button className="text-rose-700 hover:underline" onClick={() => remove(r)}>
        Sil
      </button>
    </>
  );

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center gap-3">
        <input
          className={`${inputCls} max-w-xs`}
          placeholder="Ara…"
          value={q}
          onChange={(e) => setQ(e.target.value)}
        />
        {filter && (
          <select className={`${inputCls} max-w-52`} value={f} onChange={(e) => setF(e.target.value)}>
            <option value="">Tüm {filter.label.toLocaleLowerCase("tr")}lar</option>
            {filter.options.map((o) => (
              <option key={o}>{o}</option>
            ))}
          </select>
        )}
        <span className="text-sm text-slate-500">{visible.length} kayıt</span>
        {canEdit && !editing && (
          <Button className="ml-auto" onClick={() => { setFormErr(""); setEditing({}); }}>
            + {itemLabel} ekle
          </Button>
        )}
      </div>

      {editing && (
        <Card title={editing.id ? `${itemLabel} düzenle` : `Yeni ${itemLabel.toLocaleLowerCase("tr")}`}>
          <div className="grid gap-4 sm:grid-cols-2">
            {fields.map((fd) => {
              const value = String(editing[fd.key] ?? "");
              const set = (v: string) => setEditing({ ...editing, [fd.key]: v });
              const listId = fd.suggestions ? `${table}-${fd.key}-list` : undefined;
              return (
                <div key={fd.key} className={fd.type === "textarea" || fd.key === searchKeys[0] ? "sm:col-span-2" : ""}>
                  <Field label={fd.required ? `${fd.label} *` : fd.label}>
                    {fd.type === "select" ? (
                      <select className={inputCls} value={value} onChange={(e) => set(e.target.value)}>
                        {!fd.required && <option value="">—</option>}
                        {fd.options?.map((o) => (
                          <option key={o}>{o}</option>
                        ))}
                      </select>
                    ) : fd.type === "textarea" ? (
                      <textarea className={`${inputCls} min-h-20`} value={value} onChange={(e) => set(e.target.value)} />
                    ) : (
                      <input
                        className={inputCls}
                        type={fd.type === "date" ? "date" : "text"}
                        value={value}
                        placeholder={fd.placeholder}
                        list={listId}
                        onChange={(e) => set(e.target.value)}
                      />
                    )}
                  </Field>
                  {listId && (
                    <datalist id={listId}>
                      {fd.suggestions!.map((o) => (
                        <option key={o} value={o} />
                      ))}
                    </datalist>
                  )}
                </div>
              );
            })}
          </div>
          {formErr && <div className="mt-4"><Alert>{formErr}</Alert></div>}
          <div className="mt-4 flex gap-3">
            <Button busy={busy} onClick={save}>Kaydet</Button>
            <Button variant="ghost" onClick={() => setEditing(null)}>Vazgeç</Button>
          </div>
        </Card>
      )}

      {error && <Alert>{error}</Alert>}
      {rows === null && !error ? (
        <Spinner />
      ) : (
        <>
        {/* Dar ekran: yana kaydırma yerine kartlar */}
        <ul className="grid items-start gap-3 md:grid-cols-2 xl:hidden">
          {visible.length === 0 && <li className="py-6 text-center text-sm text-slate-500">Kayıt yok.</li>}
          {visible.map((r) => (
            <li key={r.id} className="rounded-xl border border-slate-200 bg-surface p-4 text-sm shadow-sm">
              <div className="font-medium text-slate-900 [overflow-wrap:anywhere]">{cell(cols[0], r)}</div>
              <dl className="mt-3 grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5">
                {cols.slice(1).map((c) => (
                  <div key={c.key} className="contents">
                    <dt className="text-slate-500">{c.label}</dt>
                    <dd className="text-slate-700 [overflow-wrap:anywhere]">{cell(c, r)}</dd>
                  </div>
                ))}
              </dl>
              {canEdit && <div className="mt-3 flex gap-4">{actions(r)}</div>}
            </li>
          ))}
        </ul>

        <div className="hidden overflow-hidden rounded-xl border border-slate-200 bg-surface shadow-sm xl:block">
          <table className="w-full table-fixed divide-y divide-slate-200 text-sm">
            <thead className="bg-slate-50">
              <tr>
                {cols.map((c) => (
                  <th key={c.key} className={`px-3 py-2.5 text-left align-bottom text-xs font-semibold text-slate-600 ${c.width ?? ""}`}>
                    {c.label}
                  </th>
                ))}
                {canEdit && <th className={`${extraActions ? "w-28" : "w-20"} px-3 py-2.5`} />}
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {visible.length === 0 && (
                <tr>
                  <td colSpan={cols.length + 1} className="px-3 py-6 text-center text-slate-500">Kayıt yok.</td>
                </tr>
              )}
              {visible.map((r) => (
                <tr key={r.id} className="align-top hover:bg-slate-50">
                  {cols.map((c) => (
                    <td key={c.key} className={`px-3 py-2.5 text-slate-700 [overflow-wrap:anywhere] ${c.cellClass ?? ""}`}>
                      {cell(c, r)}
                    </td>
                  ))}
                  {canEdit && (
                    <td className="px-3 py-2.5">
                      <div className="flex flex-col items-end gap-1">{actions(r)}</div>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        </>
      )}
    </div>
  );
}
