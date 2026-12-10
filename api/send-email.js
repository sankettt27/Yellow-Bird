/**
 * Vercel Serverless Function — Email Relay for YellowBird.
 * Supports Brevo API, Resend API, or Gmail SMTP via environment variables only.
 */

import nodemailer from 'nodemailer';

function resolveRelaySecret() {
  return process.env.EMAIL_RELAY_SECRET || process.env.RELAY_SECRET || '';
}

function resolveFromEmail() {
  return (
    process.env.EMAIL_FROM ||
    process.env.SMTP_FROM_EMAIL ||
    process.env.SMTP_USER ||
    process.env.GMAIL_USER ||
    ''
  ).trim();
}

export default async function handler(req, res) {
  res.setHeader('Access-Control-Allow-Credentials', 'true');
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET,OPTIONS,PATCH,DELETE,POST,PUT');
  res.setHeader(
    'Access-Control-Allow-Headers',
    'X-CSRF-Token, X-Requested-With, Accept, Accept-Version, Content-Length, Content-MD5, Content-Type, Date, X-Api-Version, X-YellowBird-Secret'
  );

  if (req.method === 'OPTIONS') {
    return res.status(200).end();
  }

  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Method not allowed' });
  }

  const expectedSecret = resolveRelaySecret();
  if (!expectedSecret) {
    return res.status(500).json({ error: 'EMAIL_RELAY_SECRET is not configured on Vercel' });
  }

  const { to, subject, html, text, secret } = req.body || {};
  const providedSecret = secret || req.headers['x-yellowbird-secret'];
  if (providedSecret !== expectedSecret) {
    return res.status(401).json({ error: 'Unauthorized: invalid relay secret' });
  }

  if (!to || (!html && !text)) {
    return res.status(400).json({ error: 'Missing required fields: to, html or text' });
  }

  const fromEmail = resolveFromEmail();

  // 1. Brevo HTTP API (recommended when BREVO_API_KEY is configured)
  if (process.env.BREVO_API_KEY && fromEmail) {
    try {
      const brevoRes = await fetch('https://api.brevo.com/v3/smtp/email', {
        method: 'POST',
        headers: {
          'api-key': process.env.BREVO_API_KEY,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify({
          sender: { name: 'YellowBird Authentication', email: fromEmail },
          to: [{ email: to }],
          subject: subject || 'YellowBird Notification',
          htmlContent: html || undefined,
          textContent: text || undefined,
        }),
      });
      if (brevoRes.ok) {
        const data = await brevoRes.json();
        return res.status(200).json({ success: true, provider: 'brevo', messageId: data.messageId });
      }
      console.error('[Relay] Brevo error:', brevoRes.status, await brevoRes.text());
    } catch (err) {
      console.error('[Relay] Brevo fetch failed:', err);
    }
  }

  // 2. Resend HTTP API
  if (process.env.RESEND_API_KEY) {
    const resendFrom =
      fromEmail && !/@(gmail|yahoo|outlook|hotmail)\.com$/i.test(fromEmail)
        ? fromEmail
        : 'onboarding@resend.dev';
    try {
      const resendRes = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${process.env.RESEND_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          from: `YellowBird Authentication <${resendFrom}>`,
          to: [to],
          subject: subject || 'YellowBird Notification',
          html: html || undefined,
          text: text || undefined,
        }),
      });
      if (resendRes.ok) {
        const data = await resendRes.json();
        return res.status(200).json({ success: true, provider: 'resend', messageId: data.id });
      }
      console.error('[Relay] Resend error:', resendRes.status, await resendRes.text());
    } catch (err) {
      console.error('[Relay] Resend fetch failed:', err);
    }
  }

  // 3. SMTP fallback via configured environment credentials
  const smtpUser = (process.env.SMTP_USER || process.env.GMAIL_USER || '').trim();
  const smtpPass = (process.env.SMTP_PASSWORD || process.env.GMAIL_APP_PASSWORD || '').trim();
  if (!smtpUser || !smtpPass) {
    return res.status(500).json({ error: 'No email provider credentials configured on Vercel' });
  }

  const transporter = nodemailer.createTransport({
    host: process.env.SMTP_HOST || 'smtp.gmail.com',
    port: Number(process.env.SMTP_PORT || 465),
    secure: Number(process.env.SMTP_PORT || 465) === 465,
    auth: { user: smtpUser, pass: smtpPass },
    connectionTimeout: 15000,
    greetingTimeout: 15000,
    socketTimeout: 20000,
  });

  try {
    const info = await transporter.sendMail({
      from: `"YellowBird Authentication" <${fromEmail || smtpUser}>`,
      replyTo: fromEmail || smtpUser,
      to,
      subject: subject || 'YellowBird Notification',
      text: text || '',
      html: html || undefined,
    });
    return res.status(200).json({ success: true, provider: 'smtp', messageId: info.messageId });
  } catch (error) {
    console.error('[Relay Error] SMTP send failed:', error);
    return res.status(500).json({ error: 'SMTP send failed' });
  }
}
