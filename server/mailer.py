"""Outbound transactional mail for the gateway: the magic sign-in link, and every queued message the worker sends.

Transport only: what may be sent and to whom is decided in SQL before this module
is called (sql/28_signin.sql). The provider is picked by environment:

    SORLEAN_EMAIL_PROVIDER   resend | brevo | console. Default: resend when
                             RESEND_API_KEY is set, else brevo when BREVO_API_KEY
                             is set, else console.
    RESEND_API_KEY           key for https://resend.com (POST /emails)
    BREVO_API_KEY            key for https://brevo.com  (POST /v3/smtp/email)
    SORLEAN_MAIL_FROM        the From header, e.g. "SORlean <signin@sorlean.com>".
                             Required for resend and brevo.

`console` prints the message (link included) to the server log and reports
success — the development flow: run locally, copy the link from the terminal.
A provider error raises; the caller decides what the HTTP answer looks like
(for sign-in it stays an identical 200, so failures never leak who exists).
"""
import html as _html
import json, os, re, sys, urllib.error, urllib.request

TIMEOUT = 10


def provider(env=None):
    env = env if env is not None else os.environ
    p = (env.get("SORLEAN_EMAIL_PROVIDER") or "").strip().lower()
    if p in ("resend", "brevo", "console"):
        return p
    if env.get("RESEND_API_KEY"):
        return "resend"
    if env.get("BREVO_API_KEY"):
        return "brevo"
    return "console"


def _from_parts(env):
    """SORLEAN_MAIL_FROM as (name, address); either part may be empty."""
    raw = (env.get("SORLEAN_MAIL_FROM") or "").strip()
    m = re.fullmatch(r"\s*(?:\"?([^\"<]*)\"?\s*)?<([^>]+)>\s*", raw)
    if m:
        return (m.group(1) or "").strip(), m.group(2).strip()
    return "", raw


def send(to, subject, html_body, env=None, opener=None):
    """Deliver one message. Returns the provider's message id (or 'console').
    Raises RuntimeError on configuration or transport failure — with no
    recipient or secret in the message."""
    env = env if env is not None else os.environ
    p = provider(env)
    if p == "console":
        # Development: the mail is the log line. The sign-in link only works
        # against this very server, so printing it here is the local flow.
        print(f"[mailer] console delivery to {to}: {subject}\n{html_body}", file=sys.stderr, flush=True)
        return "console"
    name, addr = _from_parts(env)
    if not addr:
        raise RuntimeError("SORLEAN_MAIL_FROM is not set")
    if p == "resend":
        url, headers = "https://api.resend.com/emails", {"Authorization": "Bearer " + env.get("RESEND_API_KEY", "")}
        body = {"from": f"{name} <{addr}>" if name else addr, "to": [to], "subject": subject, "html": html_body}
    else:
        url, headers = "https://api.brevo.com/v3/smtp/email", {"api-key": env.get("BREVO_API_KEY", "")}
        body = {"sender": ({"name": name, "email": addr} if name else {"email": addr}),
                "to": [{"email": to}], "subject": subject, "htmlContent": html_body}
    req = urllib.request.Request(url, data=json.dumps(body).encode(), method="POST",
                                 headers={**headers, "Content-Type": "application/json"})
    try:
        with (opener or urllib.request.urlopen)(req, timeout=TIMEOUT) as r:
            data = json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{p} refused the message (HTTP {e.code})") from None
    except Exception as e:
        raise RuntimeError(f"{p} could not be reached ({type(e).__name__})") from None
    return str(data.get("id") or data.get("messageId") or "sent")


def send_invitation(to, link, name=None, inviter=None, company=None, signin_url=None, minutes=15, env=None, opener=None):
    """The invitation: who invited them to what, one button, and what to do once the link has expired (invitations are
    often opened hours later; the sign-in page sends a fresh link to the same address)."""
    who = _html.escape((name or "").split(" ")[0] or "there")
    by = _html.escape(inviter or "An administrator")
    where = _html.escape(company or "their workspace")
    url = _html.escape(link, quote=True)
    later = _html.escape(signin_url or "", quote=True)
    again = (f'<p style="color:#71717a;margin:18px 0 0;font-size:12px">The button works once, for {minutes} minutes. After that, open '
             f'<a href="{later}" style="color:#4F46E5">{later}</a> and enter this address for a fresh link.</p>') if later else ""
    body = f"""\
<div style="font-family:-apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;max-width:440px;margin:0 auto;color:#18181b">
  <h2 style="font-weight:650;margin:0 0 6px">You're invited to SORlean</h2>
  <p style="color:#52525b;margin:0 0 18px;font-size:14px">Hi {who} — {by} has given you access to {where}. There is no password: this link signs you in.</p>
  <a href="{url}" style="display:inline-block;background:#4F46E5;color:#fff;text-decoration:none;font-weight:600;font-size:15px;padding:11px 22px;border-radius:8px">Accept and sign in</a>
  {again}
  <p style="color:#a1a1aa;margin:18px 0 0;font-size:12px">Not expecting this? You can ignore it — nothing happens unless the link is used.</p>
</div>"""
    return send(to, f"{inviter or 'You are'} invited you to SORlean" if inviter else "You're invited to SORlean", body, env=env, opener=opener)


def send_signin_link(to, link, name=None, minutes=15, env=None, opener=None):
    """The magic sign-in mail: one button, the bare URL as fallback, and the
    expiry. The token stays out of the subject — subjects leak into notification
    previews and forwarding chains."""
    who = _html.escape((name or "").split(" ")[0] or "there")
    url = _html.escape(link, quote=True)
    body = f"""\
<div style="font-family:-apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;max-width:440px;margin:0 auto;color:#18181b">
  <h2 style="font-weight:650;margin:0 0 6px">Sign in to SORlean</h2>
  <p style="color:#52525b;margin:0 0 18px;font-size:14px">Hi {who} — use this link to sign in. It works once and expires in {minutes} minutes.</p>
  <a href="{url}" style="display:inline-block;background:#4F46E5;color:#fff;text-decoration:none;font-weight:600;font-size:15px;padding:11px 22px;border-radius:8px">Sign in</a>
  <p style="color:#71717a;margin:18px 0 0;font-size:12px">Or paste this address into your browser:<br>
    <span style="word-break:break-all;color:#52525b">{url}</span></p>
  <p style="color:#a1a1aa;margin:18px 0 0;font-size:12px">If you didn't request this, you can safely ignore this email — nothing happens unless the link is used.</p>
</div>"""
    return send(to, "Sign in to SORlean", body, env=env, opener=opener)
