import type { Metadata } from "next";
import { Inter } from "next/font/google";
import "./globals.css";
import { AuthProvider } from "@/components/AuthProvider";
import { AppShell } from "@/components/AppShell";

const inter = Inter({ variable: "--font-inter", subsets: ["latin", "latin-ext"] });

export const metadata: Metadata = {
  title: "Nöron Makale Takip Arayüzü",
  description: "Yapay Zeka Araştırma Merkezi makale yazım, denetim ve gönderim takibi",
};

/** Kayıtlı temayı sayfa çizilmeden önce uygular (beyaz parlama olmaz) */
const themeScript = `try{if(localStorage.getItem("noron-theme")==="dark")document.documentElement.classList.add("dark")}catch(e){}`;

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="tr" className={`${inter.variable} h-full antialiased`} suppressHydrationWarning>
      <body className="min-h-full bg-slate-50 font-sans text-slate-900">
        <script dangerouslySetInnerHTML={{ __html: themeScript }} />
        <AuthProvider>
          <AppShell>{children}</AppShell>
        </AuthProvider>
      </body>
    </html>
  );
}
