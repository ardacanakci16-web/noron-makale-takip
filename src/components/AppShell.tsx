"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import { useAuth } from "./AuthProvider";
import { ThemeToggle } from "./ThemeToggle";
import { Spinner } from "./ui";
import { ROLE_LABELS, fmtDate } from "@/lib/constants";
import { sb } from "@/lib/supabase";
import type { Notification } from "@/lib/types";

const PUBLIC_PATHS = ["/login"];
/** Çok sütunlu tablo sayfaları ekranın tamamını kullanır */
const WIDE_PATHS = ["/makale-listesi", "/yazarlar"];

export function AppShell({ children }: { children: React.ReactNode }) {
  const { user, loading } = useAuth();
  const pathname = usePathname();
  const router = useRouter();
  const isPublic = PUBLIC_PATHS.includes(pathname);

  useEffect(() => {
    if (loading) return;
    if (!user && !isPublic) router.replace("/login");
    if (user && isPublic) router.replace("/");
  }, [user, loading, isPublic, router]);

  if (isPublic) return <>{children}</>;
  if (loading || !user) return <Spinner />;

  return (
    <div className="min-h-full bg-slate-50">
      <TopBar />
      <main className={`mx-auto w-full px-4 py-8 sm:px-6 ${WIDE_PATHS.includes(pathname) ? "max-w-[1800px]" : "max-w-6xl"}`}>{children}</main>
    </div>
  );
}

function TopBar() {
  const { profile, roles, has, signOut } = useAuth();
  const pathname = usePathname();

  const links = [
    { href: "/", label: "Ana Sayfa" },
    { href: "/articles/new", label: "Yeni Makale" },
    { href: "/makale-listesi", label: "Makale Listesi" },
    { href: "/yazarlar", label: "Yazar Bilgileri" },
    { href: "/profile", label: "Profilim" },
    ...(has("admin") ? [{ href: "/admin", label: "Admin Paneli" }] : []),
  ];

  return (
    <header className="relative z-20 xl:sticky xl:top-0 border-b border-slate-200 bg-surface/90 backdrop-blur print:hidden">
      <div className="mx-auto flex min-h-16 max-w-[1800px] flex-wrap items-center gap-x-4 gap-y-1 px-4 py-2 xl:flex-nowrap sm:px-6">
        <Link href="/" className="flex shrink-0 items-center gap-2">
          <span className="grid h-8 w-8 place-items-center rounded-lg bg-indigo-600 text-sm font-bold text-white">N</span>
          <span className="hidden text-sm font-semibold leading-tight text-slate-900 sm:block">
            Nöron
            <span className="block text-[11px] font-normal text-slate-500">Makale Takip Arayüzü</span>
          </span>
        </Link>
        <nav className="order-last flex w-full flex-wrap gap-1 xl:order-none xl:w-auto xl:flex-nowrap">
          {links.map((l) => (
            <Link
              key={l.href}
              href={l.href}
              className={`whitespace-nowrap rounded-lg px-3 py-2 text-sm font-medium ${
                pathname === l.href ? "bg-indigo-50 text-indigo-700" : "text-slate-600 hover:bg-slate-100"
              }`}
            >
              {l.label}
            </Link>
          ))}
        </nav>
        <div className="ml-auto flex shrink-0 items-center gap-2">
          <ThemeToggle />
          <Bell />
          <Link href="/profile" title="Profilim" className="hidden rounded-lg px-2 py-1 text-right hover:bg-slate-100 md:block">
            <div className="text-sm font-medium text-slate-800">{profile?.full_name || profile?.email}</div>
            <div className="text-[11px] text-slate-500">{roles.map((r) => ROLE_LABELS[r]).join(" · ")}</div>
          </Link>
          <button onClick={signOut} className="rounded-lg px-3 py-2 text-sm text-slate-600 hover:bg-slate-100">
            Çıkış
          </button>
        </div>
      </div>
    </header>
  );
}

function Bell() {
  const { user } = useAuth();
  const router = useRouter();
  const [items, setItems] = useState<Notification[]>([]);
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  const load = useCallback(async () => {
    if (!user) return;
    const { data } = await sb()
      .from("notifications")
      .select("id,article_id,message,is_read,created_at")
      .eq("user_id", user.id)
      .order("created_at", { ascending: false })
      .limit(30);
    setItems(data ?? []);
  }, [user]);

  useEffect(() => {
    load();
    const t = setInterval(load, 30000);
    const onFocus = () => load();
    window.addEventListener("focus", onFocus);
    window.addEventListener("noron:refresh", onFocus);
    return () => {
      clearInterval(t);
      window.removeEventListener("focus", onFocus);
      window.removeEventListener("noron:refresh", onFocus);
    };
  }, [load]);

  useEffect(() => {
    const close = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener("mousedown", close);
    return () => document.removeEventListener("mousedown", close);
  }, []);

  const unread = items.filter((n) => !n.is_read).length;

  async function markAll() {
    const ids = items.filter((n) => !n.is_read).map((n) => n.id);
    if (!ids.length) return;
    await sb().from("notifications").update({ is_read: true }).in("id", ids);
    load();
  }

  async function openItem(n: Notification) {
    if (!n.is_read) await sb().from("notifications").update({ is_read: true }).eq("id", n.id);
    setOpen(false);
    load();
    if (n.article_id) router.push(`/articles/${n.article_id}`);
  }

  return (
    <div className="relative" ref={ref}>
      <button
        onClick={() => setOpen((o) => !o)}
        className="relative rounded-lg p-2 text-slate-600 hover:bg-slate-100"
        aria-label="Bildirimler"
      >
        <svg className="h-5 w-5" fill="none" stroke="currentColor" strokeWidth={1.8} viewBox="0 0 24 24">
          <path strokeLinecap="round" strokeLinejoin="round" d="M14.857 17.082a23.848 23.848 0 0 0 5.454-1.31A8.967 8.967 0 0 1 18 9.75V9A6 6 0 0 0 6 9v.75a8.967 8.967 0 0 1-2.312 6.022c1.733.64 3.56 1.085 5.455 1.31m5.714 0a24.255 24.255 0 0 1-5.714 0m5.714 0a3 3 0 1 1-5.714 0" />
        </svg>
        {unread > 0 && (
          <span className="absolute -right-0.5 -top-0.5 grid h-4 min-w-4 place-items-center rounded-full bg-rose-600 px-1 text-[10px] font-bold text-white">
            {unread}
          </span>
        )}
      </button>
      {open && (
        <div className="absolute right-0 mt-2 w-96 overflow-hidden rounded-xl border border-slate-200 bg-surface shadow-lg">
          <div className="flex items-center justify-between border-b border-slate-100 px-4 py-2.5">
            <span className="text-sm font-semibold text-slate-800">Bildirimler</span>
            <button onClick={markAll} className="text-xs font-medium text-indigo-700 hover:underline">
              Tümünü okundu yap
            </button>
          </div>
          <ul className="max-h-96 overflow-y-auto">
            {items.length === 0 && <li className="px-4 py-6 text-center text-sm text-slate-500">Bildirim yok.</li>}
            {items.map((n) => (
              <li key={n.id}>
                <button
                  onClick={() => openItem(n)}
                  className={`block w-full px-4 py-3 text-left hover:bg-slate-50 ${n.is_read ? "" : "bg-indigo-50/50"}`}
                >
                  <div className="flex gap-2">
                    {!n.is_read && <span className="mt-1.5 h-2 w-2 shrink-0 rounded-full bg-indigo-600" />}
                    <div>
                      <p className="text-sm text-slate-800">{n.message}</p>
                      <p className="mt-0.5 text-xs text-slate-500">{fmtDate(n.created_at)}</p>
                    </div>
                  </div>
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}
