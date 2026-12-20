"use client";

import { useState } from "react";
import { Alert, Button, Field, inputCls } from "@/components/ui";
import { ThemeToggle } from "@/components/ThemeToggle";
import { errMsg, sb } from "@/lib/supabase";
import { isEduTr } from "@/lib/constants";

export default function LoginPage() {
  const [mode, setMode] = useState<"login" | "register" | "forgot">("login");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [fullName, setFullName] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [info, setInfo] = useState("");

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    setInfo("");
    setBusy(true);
    try {
      if (mode === "login") {
        const { error } = await sb().auth.signInWithPassword({ email: email.trim(), password });
        if (error) throw error;
      } else if (mode === "forgot") {
        const { error } = await sb().auth.resetPasswordForEmail(email.trim().toLowerCase(), {
          redirectTo: `${window.location.origin}/profile?reset=1`,
        });
        if (error) throw error;
        setInfo("Şifre sıfırlama bağlantısı e-posta adresinize gönderildi. Bağlantıya tıklayıp yeni şifrenizi belirleyin.");
        setMode("login");
      } else {
        if (fullName.trim().length < 3) throw new Error("Ad soyad giriniz.");
        if (!isEduTr(email)) throw new Error("Yalnızca edu.tr uzantılı e-posta adresleriyle kayıt olunabilir.");
        if (password.length < 8) throw new Error("Şifre en az 8 karakter olmalıdır.");
        const { data, error } = await sb().auth.signUp({
          email: email.trim(),
          password,
          options: { data: { full_name: fullName.trim() }, emailRedirectTo: window.location.origin },
        });
        if (error) throw error;
        if (!data.session) {
          setInfo("Kayıt alındı. E-posta adresinize gelen doğrulama bağlantısına tıklayıp giriş yapabilirsiniz.");
          setMode("login");
        }
      }
    } catch (e) {
      const m = errMsg(e);
      setError(
        m.includes("Invalid login credentials")
          ? "E-posta veya şifre hatalı."
          : m.includes("Email not confirmed")
            ? "E-posta adresiniz henüz doğrulanmadı. Gelen kutunuzu kontrol edin."
            : m.includes("already registered")
              ? "Bu e-posta ile zaten kayıt olunmuş."
              : m.includes("Database error")
                ? "Kayıt tamamlanamadı. Yalnızca edu.tr uzantılı e-posta adresleri kabul edilir."
                : m.toLowerCase().includes("rate limit")
                  ? "Çok fazla deneme yapıldı. Lütfen birkaç dakika sonra tekrar deneyin."
                  : m,
      );
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="grid min-h-screen lg:grid-cols-2">
      <div className="hidden flex-col justify-between bg-gradient-to-br from-[#4338ca] via-indigo-600 to-violet-600 p-12 text-white lg:flex">
        <div className="flex items-center gap-3">
          <span className="grid h-10 w-10 place-items-center rounded-xl bg-white/15 text-lg font-bold">N</span>
          <span className="text-lg font-semibold">Nöron</span>
        </div>
        <div>
          <h1 className="text-4xl font-semibold leading-tight">Makale Takip Arayüzü</h1>
          <p className="mt-4 max-w-md text-indigo-100">
            Yapay Zeka Araştırma Merkezi makalelerinin yazımdan iç denetime, hakem değerlendirmesinden dergi
            gönderimine kadar tüm sürecini tek yerden yönetin.
          </p>
          <ol className="mt-8 space-y-2 text-sm text-indigo-100">
            {["Birincil & İkincil Editör onayı", "3 iç hakem değerlendirmesi", "24 saatlik submit izni ve kontrol listesi", "Dergi revizyon ve kabul takibi"].map((s, i) => (
              <li key={s} className="flex items-center gap-3">
                <span className="grid h-6 w-6 place-items-center rounded-full bg-white/15 text-xs">{i + 1}</span>
                {s}
              </li>
            ))}
          </ol>
        </div>
        <p className="text-xs text-indigo-100">Yapay Zeka Araştırma Merkezi</p>
      </div>

      <div className="relative flex items-center justify-center bg-slate-50 p-6">
        <ThemeToggle className="absolute right-4 top-4" />
        <div className="w-full max-w-sm">
          <h2 className="text-2xl font-semibold text-slate-900">
            {mode === "login" ? "Giriş yap" : mode === "register" ? "Kayıt ol" : "Şifremi unuttum"}
          </h2>
          <p className="mt-1 text-sm text-slate-500">
            {mode === "login"
              ? "Hesabınızla devam edin."
              : mode === "register"
                ? "Yalnızca edu.tr uzantılı e-postalarla kayıt olunabilir. Kayıttan sonra e-postanızı doğrulamanız gerekir."
                : "E-posta adresinize şifre sıfırlama bağlantısı gönderilir."}
          </p>

          <form onSubmit={submit} className="mt-8 space-y-4">
            {mode === "register" && (
              <Field label="Ad Soyad">
                <input className={inputCls} value={fullName} onChange={(e) => setFullName(e.target.value)} required />
              </Field>
            )}
            <Field label="E-posta" hint={mode === "register" ? "ör. ad.soyad@ogr.universite.edu.tr" : undefined}>
              <input type="email" className={inputCls} value={email} onChange={(e) => setEmail(e.target.value)} required />
            </Field>
            {mode !== "forgot" && (
              <Field label="Şifre">
                <input type="password" className={inputCls} value={password} onChange={(e) => setPassword(e.target.value)} required />
              </Field>
            )}
            {mode === "login" && (
              <button
                type="button"
                className="text-sm font-medium text-indigo-700 hover:underline"
                onClick={() => {
                  setMode("forgot");
                  setError("");
                  setInfo("");
                }}
              >
                Şifremi unuttum
              </button>
            )}
            {error && <Alert>{error}</Alert>}
            {info && <Alert kind="success">{info}</Alert>}
            <Button type="submit" busy={busy} className="w-full">
              {mode === "login" ? "Giriş yap" : mode === "register" ? "Kayıt ol" : "Sıfırlama bağlantısı gönder"}
            </Button>
          </form>

          <p className="mt-6 text-center text-sm text-slate-600">
            {mode === "login" ? "Hesabınız yok mu?" : "Zaten hesabınız var mı?"}{" "}
            <button
              className="font-medium text-indigo-700 hover:underline"
              onClick={() => {
                setMode(mode === "login" ? "register" : "login");
                setError("");
              }}
            >
              {mode === "login" ? "Kayıt olun" : "Giriş yapın"}
            </button>
          </p>
        </div>
      </div>
    </div>
  );
}

