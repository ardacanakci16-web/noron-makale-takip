"use client";

import { useState } from "react";
import { useAuth } from "@/components/AuthProvider";
import { Alert, Button, Card, Field, inputCls } from "@/components/ui";
import { ROLE_LABELS } from "@/lib/constants";
import { errMsg, sb } from "@/lib/supabase";

export default function ProfilePage() {
  const { user, profile, roles, refresh } = useAuth();
  const [name, setName] = useState(profile?.full_name ?? "");
  const [email, setEmail] = useState(profile?.email ?? user?.email ?? "");
  const [busy, setBusy] = useState<"name" | "email" | null>(null);
  const [msg, setMsg] = useState<{ kind: "error" | "success" | "info"; text: string } | null>(null);

  async function saveName(e: React.FormEvent) {
    e.preventDefault();
    if (!user) return;
    setMsg(null);
    if (name.trim().length < 3) return setMsg({ kind: "error", text: "Ad soyad giriniz." });
    setBusy("name");
    const { error } = await sb().from("profiles").update({ full_name: name.trim() }).eq("id", user.id);
    setBusy(null);
    if (error) return setMsg({ kind: "error", text: errMsg(error) });
    await refresh();
    setMsg({ kind: "success", text: "Ad soyad güncellendi." });
  }

  async function saveEmail(e: React.FormEvent) {
    e.preventDefault();
    setMsg(null);
    const next = email.trim().toLowerCase();
    if (!next || next === user?.email?.toLowerCase()) return setMsg({ kind: "info", text: "E-posta zaten bu." });
    if (!confirm(`E-posta adresiniz "${next}" olarak değiştirilsin mi? Bundan sonra bu adresle giriş yapacaksınız.`)) return;
    setBusy("email");
    try {
      const { data, error } = await sb().auth.updateUser({ email: next });
      if (error) throw error;
      await refresh();
      if (data.user?.email?.toLowerCase() === next) {
        setMsg({ kind: "success", text: "E-posta adresiniz güncellendi. Bu e-postaya tanımlı roller varsa hesabınıza eklendi." });
      } else {
        setMsg({ kind: "info", text: "Değişikliği tamamlamak için e-postanıza gelen onay bağlantısına tıklayın." });
      }
    } catch (e) {
      const m = errMsg(e);
      setMsg({
        kind: "error",
        text: m.includes("already been registered") || m.includes("already registered") ? "Bu e-posta başka bir hesapta kullanılıyor." : m,
      });
    } finally {
      setBusy(null);
    }
  }

  return (
    <div className="mx-auto max-w-2xl space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-slate-900">Profilim</h1>
        <p className="mt-1 text-sm text-slate-500">Rolleriniz: {roles.map((r) => ROLE_LABELS[r]).join(", ")}</p>
      </div>

      {msg && <Alert kind={msg.kind}>{msg.text}</Alert>}

      <Card title="Ad soyad">
        <form onSubmit={saveName} className="flex flex-col gap-3 sm:flex-row sm:items-end">
          <div className="flex-1">
            <Field label="Ad Soyad">
              <input className={inputCls} value={name} onChange={(e) => setName(e.target.value)} />
            </Field>
          </div>
          <Button type="submit" busy={busy === "name"}>
            Kaydet
          </Button>
        </form>
      </Card>

      <Card title="E-posta adresi">
        <form onSubmit={saveEmail} className="space-y-3">
          <p className="text-sm text-slate-600">
            Yanlış e-postayla kayıt olduysanız buradan düzeltebilirsiniz. Doğru e-postaya tanımlı roller (editör, hakem)
            varsa otomatik olarak hesabınıza eklenir.
          </p>
          <div className="flex flex-col gap-3 sm:flex-row sm:items-end">
            <div className="flex-1">
              <Field label="E-posta">
                <input type="email" className={inputCls} value={email} onChange={(e) => setEmail(e.target.value)} />
              </Field>
            </div>
            <Button type="submit" busy={busy === "email"}>
              E-postayı değiştir
            </Button>
          </div>
        </form>
      </Card>
    </div>
  );
}
