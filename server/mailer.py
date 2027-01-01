"""Outbound transactional mail for the gateway: the magic sign-in link, and every queued message the worker sends.

Transport only: what may be sent and to whom is decided in SQL before this module
is called (sql/28_signin.sql). The provider is picked by environment:

    SORLEAN_EMAIL_PROVIDER   resend | brevo | smtp | console. Default: resend when
                             RESEND_API_KEY is set, else brevo when BREVO_API_KEY
                             is set, else smtp when SORLEAN_SMTP_HOST is set, else
                             console.
    RESEND_API_KEY           key for https://resend.com (POST /emails)
    BREVO_API_KEY            key for https://brevo.com  (POST /v3/smtp/email)
    SORLEAN_SMTP_HOST        any SMTP server: the host name
    SORLEAN_SMTP_PORT        default 587, or 465 with SORLEAN_SMTP_SECURITY=ssl
    SORLEAN_SMTP_SECURITY    starttls (default) | ssl. The connection is always
                             encrypted and the certificate verified.
    SORLEAN_SMTP_USER        the account's user name
    SORLEAN_SMTP_PASSWORD    its password or token
    SORLEAN_MAIL_FROM        the From header, e.g. "SORlean <signin@sorlean.com>".
                             Required for resend, brevo and smtp.

A mail server recorded in the database (comms.mail_server) sends the deliveries
that name it. Its password stays here, in a pair of variables:

    SORLEAN_SMTP_PASSWORD_<NAME>   the password; the record names this variable
    SORLEAN_SMTP_HOST_<NAME>       the host that password may be sent to

`console` prints the message (link included) to the server log and reports
success — the development flow: run locally, copy the link from the terminal.
A provider error raises; the caller decides what the HTTP answer looks like
(for sign-in it stays an identical 200, so failures never leak who exists).
"""
import html as _html
import json, os, re, smtplib, ssl, sys, urllib.error, urllib.request
from email.message import EmailMessage
from email.utils import formatdate, make_msgid

TIMEOUT = 10


def provider(env=None):
    env = env if env is not None else os.environ
    p = (env.get("SORLEAN_EMAIL_PROVIDER") or "").strip().lower()
    if p in ("resend", "brevo", "smtp", "console"):
        return p
    if env.get("RESEND_API_KEY"):
        return "resend"
    if env.get("BREVO_API_KEY"):
        return "brevo"
    if env.get("SORLEAN_SMTP_HOST"):
        return "smtp"
    return "console"


def smtp_settings(env):
    """(host, port, security) from SORLEAN_SMTP_*; raises RuntimeError naming the variable that is wrong."""
    host = (env.get("SORLEAN_SMTP_HOST") or "").strip()
    if not host:
        raise RuntimeError("SORLEAN_SMTP_HOST is not set")
    raw = (env.get("SORLEAN_SMTP_SECURITY") or "").strip().lower()
    port = (env.get("SORLEAN_SMTP_PORT") or "").strip()
    if port and not port.isdigit():
        raise RuntimeError("SORLEAN_SMTP_PORT is not a number")
    security = raw or ("ssl" if port == "465" else "starttls")
    if security not in ("starttls", "ssl"):
        raise RuntimeError("SORLEAN_SMTP_SECURITY is neither starttls nor ssl")
    return host, int(port or (465 if security == "ssl" else 587)), security


def smtp_connect(host, port, security):
    """An encrypted SMTP connection with the certificate verified."""
    context = ssl.create_default_context()
    if security == "ssl":
        return smtplib.SMTP_SSL(host, port, timeout=TIMEOUT, context=context)
    server = smtplib.SMTP(host, port, timeout=TIMEOUT)
    try:
        server.starttls(context=context)
    except Exception:
        server.close()
        raise
    return server


SERVER_VARIABLE = re.compile(r"SORLEAN_SMTP_PASSWORD_([A-Z0-9_]+)")


def server_password(host, variable, env):
    """The password of a mail server recorded in the database (comms.mail_server.secret_variable names the variable).
    The environment decides where a password may go: SORLEAN_SMTP_HOST_<NAME> must name the very host the record
    asks for, so a record pointing a known variable at another host gets nothing. Raises RuntimeError otherwise."""
    m = SERVER_VARIABLE.fullmatch(variable or "")
    if not m:
        raise RuntimeError("the mail server's secret_variable is not a SORLEAN_SMTP_PASSWORD_<NAME>")
    password = env.get(variable) or ""
    if not password:
        raise RuntimeError(f"{variable} is not set")
    allowed = (env.get("SORLEAN_SMTP_HOST_" + m.group(1)) or "").strip().lower()
    if not allowed or allowed != (host or "").strip().lower():
        raise RuntimeError(f"SORLEAN_SMTP_HOST_{m.group(1)} does not name this mail server's host")
    return password


def send_through(server, to, subject, html_body, env=None, connect=None):
    """Deliver one message through a mail server of the database: `server` carries host, port, security, user,
    variable and sender (None = SORLEAN_MAIL_FROM). Returns the Message-ID. Raises RuntimeError like send()."""
    env = env if env is not None else os.environ
    if server.get("security") not in ("starttls", "ssl"):
        raise RuntimeError("the mail server asks for an unencrypted connection")
    password = server_password(server.get("host"), server.get("variable"), env)
    name, addr = _from_parts({"SORLEAN_MAIL_FROM": server.get("sender")} if server.get("sender") else env)
    if not addr:
        raise RuntimeError("SORLEAN_MAIL_FROM is not set")
    return _smtp(to, subject, html_body, name, addr, server["host"], int(server["port"]), server["security"],
                 server.get("user") or "", password, connect)


def _send_smtp(to, subject, html_body, name, addr, env, connect):
    host, port, security = smtp_settings(env)
    return _smtp(to, subject, html_body, name, addr, host, port, security,
                 env.get("SORLEAN_SMTP_USER") or "", env.get("SORLEAN_SMTP_PASSWORD") or "", connect)


def _smtp(to, subject, html_body, name, addr, host, port, security, user, password, connect):
    msg = EmailMessage()
    msg["From"] = f"{name} <{addr}>" if name else addr
    msg["To"] = to
    msg["Subject"] = subject
    msg["Date"] = formatdate(localtime=False)
    msg["Message-ID"] = make_msgid(domain=addr.rsplit("@", 1)[-1] or None)
    msg.set_content(html_body, subtype="html")
    try:
        server = (connect or smtp_connect)(host, port, security)
        try:
            if user:
                server.login(user, password)
            server.send_message(msg, from_addr=addr, to_addrs=[to])
        finally:
            try:
                server.quit()
            except Exception:
                pass
    except smtplib.SMTPAuthenticationError:
        raise RuntimeError("smtp refused the user name or password") from None
    except smtplib.SMTPResponseException as e:
        raise RuntimeError(f"smtp refused the message (code {e.smtp_code})") from None
    except smtplib.SMTPRecipientsRefused:
        raise RuntimeError("smtp refused the recipient") from None
    except Exception as e:
        raise RuntimeError(f"smtp could not be reached ({type(e).__name__})") from None
    return msg["Message-ID"]


def _from_parts(env):
    """SORLEAN_MAIL_FROM as (name, address); either part may be empty."""
    raw = (env.get("SORLEAN_MAIL_FROM") or "").strip()
    m = re.fullmatch(r"\s*(?:\"?([^\"<]*)\"?\s*)?<([^>]+)>\s*", raw)
    if m:
        return (m.group(1) or "").strip(), m.group(2).strip()
    return "", raw


def send(to, subject, html_body, env=None, opener=None, connect=None):
    """Deliver one message. Returns the provider's message id (or 'console'; the Message-ID header over SMTP).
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
    if p == "smtp":
        return _send_smtp(to, subject, html_body, name, addr, env, connect)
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
