import { createClient } from "@supabase/supabase-js";
import nodemailer from "nodemailer";

/**
 * Bildirim e-postası gönderir.
 * Supabase, her yeni bildirimde buraya yalnızca {id, token} yollar (pg_net).
 * İçerik, claim_notification_email ile alınır: token eşleşmezse veya e-posta
 * zaten gönderildiyse hiçbir şey dönmez. Bu yüzden uç nokta kötüye kullanılamaz.
 */
export async function POST(request: Request) {
  let body: { id?: unknown; token?: unknown };
  try {
    body = await request.json();
  } catch {
    return Response.json({ ok: false }, { status: 400 });
  }
  const id = Number(body.id);
  const token = String(body.token ?? "");
  if (!Number.isInteger(id) || !/^[0-9a-f-]{36}$/i.test(token)) return Response.json({ ok: false }, { status: 400 });

  const user = process.env.SMTP_USER;
  const pass = process.env.SMTP_PASS;
  if (!user || !pass) return Response.json({ ok: false, error: "SMTP ayarlı değil" }, { status: 503 });

  const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await supabase.rpc("claim_notification_email", { p_id: id, p_token: token });
  if (error) return Response.json({ ok: false }, { status: 500 });
  const n = (data as { email: string; full_name: string; message: string; article_id: string | null; article_title: string | null }[])?.[0];
  if (!n) return Response.json({ ok: true, sent: false });

  const site = (process.env.SITE_URL || "https://noron-makale-takip.vercel.app").replace(/\/$/, "");
  const link = n.article_id ? `${site}/articles/${n.article_id}` : site;

  const transporter = nodemailer.createTransport({
    host: process.env.SMTP_HOST || "smtp.gmail.com",
    port: Number(process.env.SMTP_PORT || 465),
    secure: true,
    auth: { user, pass },
  });

  try {
    await transporter.sendMail({
      from: `"Nöron Makale Takip" <${user}>`,
      to: n.email,
      subject: `Nöron: ${truncate(n.message, 90)}`,
      text: `Merhaba ${n.full_name || ""},\n\n${n.message}\n\n${link}\n\n— Nöron Makale Takip Arayüzü`,
      html: emailHtml(n.full_name, n.message, link),
    });
  } catch {
    return Response.json({ ok: false, error: "E-posta gönderilemedi" }, { status: 502 });
  }

  return Response.json({ ok: true, sent: true });
}

function truncate(s: string, n: number) {
  return s.length > n ? s.slice(0, n - 1) + "…" : s;
}

function esc(s: string) {
  return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

function emailHtml(name: string, message: string, link: string) {
  return `<!DOCTYPE html><html><body style="margin:0;background:#f8fafc;font-family:Segoe UI,Arial,sans-serif;color:#0f172a">
<table width="100%" cellpadding="0" cellspacing="0" style="padding:32px 16px"><tr><td align="center">
<table width="560" cellpadding="0" cellspacing="0" style="max-width:560px;background:#fff;border:1px solid #e2e8f0;border-radius:14px">
<tr><td style="padding:22px 28px;border-bottom:1px solid #f1f5f9">
<span style="display:inline-block;width:30px;height:30px;line-height:30px;text-align:center;border-radius:8px;background:#4f46e5;color:#fff;font-weight:700">N</span>
<span style="margin-left:10px;font-weight:600;font-size:15px">Nöron Makale Takip Arayüzü</span></td></tr>
<tr><td style="padding:26px 28px">
<p style="margin:0 0 14px;font-size:15px">Merhaba ${esc(name || "")},</p>
<p style="margin:0 0 24px;font-size:15px;line-height:1.55">${esc(message)}</p>
<a href="${esc(link)}" style="display:inline-block;background:#4f46e5;color:#fff;text-decoration:none;padding:11px 18px;border-radius:9px;font-size:14px;font-weight:600">Sistemde görüntüle</a>
</td></tr>
<tr><td style="padding:16px 28px;border-top:1px solid #f1f5f9;font-size:12px;color:#64748b">Bu e-posta Yapay Zeka Araştırma Merkezi makale takip sisteminden otomatik gönderilmiştir.</td></tr>
</table></td></tr></table></body></html>`;
}
