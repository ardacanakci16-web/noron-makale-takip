"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { Alert, Button, Card, Field, Spinner, inputCls } from "@/components/ui";
import { ASSIGNABLE_ROLES, ROLE_LABELS, fmtDate } from "@/lib/constants";
import { errMsg, sb } from "@/lib/supabase";
import type { AuditLog, Profile, Role } from "@/lib/types";

type Invite = { email: string; role: Role; created_at: string };

const ENTITY_LABELS: Record<string, string> = {
  article: "Makale",
  article_file: "Dosya",
  user_role: "Rol",
  role_invite: "Rol Daveti",
  publication: "Makale Listesi",
  researcher: "Yazar Bilgisi",
};

function downloadAuditCsv(logs: AuditLog[]) {
  const esc = (v: unknown) => `"${String(v ?? "").replace(/"/g, '""')}"`;
  const header = ["ID", "Tarih", "İşlemi Yapan", "Varlık", "İşlem", "Özet"];
  const lines = [
    header.map(esc).join(","),
    ...logs.map((l) => [l.id, l.created_at, l.actor_email || "Sistem", ENTITY_LABELS[l.entity_type] || l.entity_type, l.action, l.summary].map(esc).join(",")),
  ];
  const blob = new Blob(["\uFEFF" + lines.join("\r\n")], { type: "text/csv;charset=utf-8;" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = `noron-iso9001-denetim-kayitlari-${new Date().toISOString().slice(0, 10)}.csv`;
  a.click();
  URL.revokeObjectURL(url);
}

export default function AdminPage() {
  const { has, user, refresh } = useAuth();
  const [people, setPeople] = useState<(Profile & { created_at: string })[] | null>(null);
  const [roles, setRoles] = useState<Map<string, Set<Role>>>(new Map());
  const [invites, setInvites] = useState<Invite[]>([]);
  const [auditLogs, setAuditLogs] = useState<AuditLog[]>([]);
  const [auditFilter, setAuditFilter] = useState("");
  const [q, setQ] = useState("");
  const [error, setError] = useState("");
  const [pending, setPending] = useState<string | null>(null);

  const [invEmail, setInvEmail] = useState("");
  const [invRoles, setInvRoles] = useState<Role[]>([]);
  const [invBusy, setInvBusy] = useState(false);

  const load = useCallback(async () => {
    const [p, r, i, al] = await Promise.all([
      sb().from("profiles").select("id,email,full_name,created_at").order("created_at"),
      sb().from("user_roles").select("user_id,role"),
      sb().from("role_invites").select("*").order("created_at", { ascending: false }),
      sb().from("audit_logs").select("*").order("created_at", { ascending: false }).limit(100),
    ]);
    const m = new Map<string, Set<Role>>();
    for (const x of r.data ?? []) {
      if (!m.has(x.user_id)) m.set(x.user_id, new Set());
      m.get(x.user_id)!.add(x.role as Role);
    }
    setPeople(p.data ?? []);
    setRoles(m);
    setInvites(i.data ?? []);
    setAuditLogs((al.data as AuditLog[]) ?? []);
  }, []);

  useEffect(() => {
    if (has("admin")) load();
  }, [has, load]);

  const filtered = useMemo(() => {
    const t = q.trim().toLocaleLowerCase("tr");
    return (people ?? []).filter((p) => !t || p.email.includes(t) || p.full_name.toLocaleLowerCase("tr").includes(t));
  }, [people, q]);

  if (!has("admin")) return <Alert>Bu sayfa yalnızca Admin içindir.</Alert>;
  if (!people) return <Spinner />;

  async function toggle(uid: string, role: Role, on: boolean) {
    setError("");
    setPending(uid + role);
    try {
      if (on) {
        const { error } = await sb().from("user_roles").insert({ user_id: uid, role });
        if (error) throw error;
      } else {
        const { error } = await sb().from("user_roles").delete().eq("user_id", uid).eq("role", role);
        if (error) throw error;
      }
      await load();
      if (uid === user?.id) await refresh();
    } catch (e) {
      setError(errMsg(e));
    } finally {
      setPending(null);
    }
  }

  async function addInvite(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    const email = invEmail.trim().toLowerCase();
    if (!email || invRoles.length === 0) return setError("E-posta ve en az bir rol seçin.");
    const existing = people!.find((p) => p.email === email);
    setInvBusy(true);
    try {
      if (existing) {
        // Kayıtlı kullanıcıya doğrudan ata
        const rows = invRoles.filter((r) => !roles.get(existing.id)?.has(r)).map((role) => ({ user_id: existing.id, role }));
        if (rows.length) {
          const { error } = await sb().from("user_roles").insert(rows);
          if (error) throw error;
        }
      } else {
        const { error } = await sb()
          .from("role_invites")
          .upsert(invRoles.map((role) => ({ email, role })), { onConflict: "email,role", ignoreDuplicates: true });
        if (error) throw error;
      }
      setInvEmail("");
      setInvRoles([]);
      await load();
    } catch (e) {
      setError(errMsg(e));
    } finally {
      setInvBusy(false);
    }
  }

  async function removeInvite(inv: Invite) {
    await sb().from("role_invites").delete().eq("email", inv.email).eq("role", inv.role);
    load();
  }

  const counts = ASSIGNABLE_ROLES.map((r) => ({
    r,
    n: [...roles.values()].filter((s) => s.has(r)).length,
  }));

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-slate-900">Admin Paneli</h1>
        <p className="mt-1 text-sm text-slate-500">
          Kullanıcılara Birincil Editör, İkincil Editör ve Hakem rolleri atayın. Bir kişi birden fazla role sahip olabilir.
        </p>
      </div>

      <div className="grid gap-4 sm:grid-cols-5">
        <div className="rounded-xl border border-slate-200 bg-surface p-4 shadow-sm">
          <div className="text-xs text-slate-500">Kullanıcı</div>
          <div className="text-2xl font-semibold">{people.length}</div>
        </div>
        {counts.map(({ r, n }) => (
          <div key={r} className="rounded-xl border border-slate-200 bg-surface p-4 shadow-sm">
            <div className="text-xs text-slate-500">{ROLE_LABELS[r]}</div>
            <div className="text-2xl font-semibold">{n}</div>
          </div>
        ))}
      </div>

      {error && <Alert>{error}</Alert>}

      <Card title="E-posta ile rol ata">
        <form onSubmit={addInvite} className="space-y-4">
          <p className="text-sm text-slate-600">
            Kişi henüz kayıt olmadıysa rol bekletilir ve bu e-postayla kayıt olduğunda otomatik atanır. Kayıtlıysa hemen atanır.
          </p>
          <div className="grid gap-4 md:grid-cols-[1fr_auto_auto] md:items-end">
            <Field label="E-posta">
              <input type="email" className={inputCls} value={invEmail} onChange={(e) => setInvEmail(e.target.value)} />
            </Field>
            <div className="flex flex-wrap gap-2">
              {ASSIGNABLE_ROLES.filter((r) => r !== "admin").map((r) => (
                <label
                  key={r}
                  className={`cursor-pointer rounded-lg px-3 py-2 text-sm ring-1 ring-inset ${
                    invRoles.includes(r) ? "bg-indigo-50 text-indigo-700 ring-indigo-300" : "text-slate-600 ring-slate-300"
                  }`}
                >
                  <input
                    type="checkbox"
                    className="hidden"
                    checked={invRoles.includes(r)}
                    onChange={(e) => setInvRoles(e.target.checked ? [...invRoles, r] : invRoles.filter((x) => x !== r))}
                  />
                  {ROLE_LABELS[r]}
                </label>
              ))}
            </div>
            <Button type="submit" busy={invBusy}>
              Ata
            </Button>
          </div>
        </form>
        {invites.length > 0 && (
          <div className="mt-5 border-t border-slate-100 pt-4">
            <div className="mb-2 text-xs font-medium uppercase tracking-wide text-slate-500">Kayıt bekleyen atamalar</div>
            <ul className="divide-y divide-slate-100 text-sm">
              {invites.map((i) => (
                <li key={i.email + i.role} className="flex items-center gap-3 py-2">
                  <span className="flex-1 text-slate-800">{i.email}</span>
                  <span className="text-slate-600">{ROLE_LABELS[i.role]}</span>
                  <span className="text-xs text-slate-400">{fmtDate(i.created_at)}</span>
                  <button onClick={() => removeInvite(i)} className="text-xs text-rose-700 hover:underline">
                    Sil
                  </button>
                </li>
              ))}
            </ul>
          </div>
        )}
      </Card>

      <Card
        title="Kullanıcılar ve roller"
        actions={
          <input placeholder="Ara…" className="rounded-lg border border-slate-300 px-3 py-1 text-sm" value={q} onChange={(e) => setQ(e.target.value)} />
        }
      >
        <div className="-mx-5 -my-5 overflow-x-auto">
          <table className="w-full text-sm">
            <thead className="bg-slate-50 text-left text-xs uppercase tracking-wide text-slate-500">
              <tr>
                <th className="px-5 py-2.5 font-medium">Kullanıcı</th>
                {ASSIGNABLE_ROLES.map((r) => (
                  <th key={r} className="px-3 py-2.5 text-center font-medium">
                    {ROLE_LABELS[r]}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {filtered.map((p) => (
                <tr key={p.id} className="hover:bg-slate-50">
                  <td className="px-5 py-3">
                    <div className="font-medium text-slate-900">{p.full_name || "—"}</div>
                    <div className="text-xs text-slate-500">{p.email}</div>
                  </td>
                  {ASSIGNABLE_ROLES.map((r) => {
                    const on = roles.get(p.id)?.has(r) ?? false;
                    const locked = r === "admin" && p.id === user?.id;
                    return (
                      <td key={r} className="px-3 py-3 text-center">
                        <input
                          type="checkbox"
                          className="h-4 w-4 accent-indigo-600 disabled:opacity-40"
                          checked={on}
                          disabled={locked || pending === p.id + r}
                          title={locked ? "Kendi Admin yetkinizi kaldıramazsınız" : undefined}
                          onChange={(e) => toggle(p.id, r, e.target.checked)}
                        />
                      </td>
                    );
                  })}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Card>

      <Card
        title="ISO 9001 Denetim Kayıtları (Değiştirilemez)"
        actions={
          <div className="flex items-center gap-2">
            <select
              value={auditFilter}
              onChange={(e) => setAuditFilter(e.target.value)}
              className="rounded-lg border border-slate-300 px-2 py-1 text-xs"
            >
              <option value="">Tüm kayıtlar</option>
              {Object.entries(ENTITY_LABELS).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
            {auditLogs.length > 0 && (
              <Button variant="secondary" onClick={() => downloadAuditCsv(auditLogs)}>
                CSV İndir
              </Button>
            )}
          </div>
        }
      >
        {auditLogs.length === 0 ? (
          <p className="text-sm text-slate-500">
            Henüz denetim kaydı yok. Rol, Makale Listesi, Yazar Bilgisi değişiklikleri ve gerekçeli makale silme işlemleri
            otomatik olarak buraya kaydedilir.
          </p>
        ) : (
          <div className="-mx-5 -my-5 overflow-x-auto">
            <table className="w-full text-xs">
              <thead className="bg-slate-50 text-left uppercase tracking-wide text-slate-500">
                <tr>
                  <th className="px-4 py-2.5 font-medium">Tarih</th>
                  <th className="px-4 py-2.5 font-medium">İşlemi Yapan</th>
                  <th className="px-4 py-2.5 font-medium">Alan</th>
                  <th className="px-4 py-2.5 font-medium">İşlem</th>
                  <th className="px-4 py-2.5 font-medium">Özet</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {auditLogs
                  .filter((l) => !auditFilter || l.entity_type === auditFilter)
                  .map((l) => (
                    <tr key={l.id} className="hover:bg-slate-50">
                      <td className="whitespace-nowrap px-4 py-2.5 text-slate-500">{fmtDate(l.created_at)}</td>
                      <td className="whitespace-nowrap px-4 py-2.5 text-slate-700">{l.actor_email || "Sistem"}</td>
                      <td className="whitespace-nowrap px-4 py-2.5 text-slate-600">{ENTITY_LABELS[l.entity_type] || l.entity_type}</td>
                      <td className="whitespace-nowrap px-4 py-2.5 font-mono font-medium text-slate-700">{l.action}</td>
                      <td className="px-4 py-2.5 text-slate-800">{l.summary}</td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>
    </div>
  );
}
