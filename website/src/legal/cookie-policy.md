## 1. Introduction

### 1.1 What this policy covers

This Cookie Policy explains which cookies and which browser-storage items **{{companyName}}** ("**JoobQ**", "**we**", "**us**") sets or reads when you use:

- the websites at **joobq.io** and **joobq-website.onrender.com** (the latter is a mirror of the same site; this policy applies identically to both), and the documentation published there at `/docs` (together, the "**Sites**"); and
- the licensing and account portal at **app.joobq.io**, including its web console (the "**Portal**").

These are the same terms the [Terms of Service](/terms) and the [Privacy Policy](/privacy) use. This policy is part of how we explain, in Section 5.4 of the Privacy Policy, what we put on your device. Personal data is handled as the Privacy Policy describes.

It does **not** cover JoobQ OSS, which sends us nothing, or the JoobQUI console that you run on your own infrastructure (the "**Self-Hosted Software**"), which is your deployment and sets its own cookies on your own domain. Section 5 lists the two cookies that "Sign in with JoobQ" makes that server set, because the Portal is involved in them.

### 1.2 Cookies and browser storage

A **cookie** is a small piece of text that a website asks your browser to keep and send back with later requests. **Browser storage** (`localStorage` and `sessionStorage`) is similar, but its contents stay in your browser and are read by the page's own scripts: your browser does not send them to a server on its own. `localStorage` stays until you or the page remove it. `sessionStorage` is private to one browser tab and ends when that tab closes. We call cookies and browser-storage items together "**items**" in this policy.

### 1.3 In short

- Every item below is **first-party** (set by our own addresses) and **strictly necessary** to sign you in and secure your session, or a **preference** that you chose or that only remembers your own display settings on your own device.
- We use **no advertising cookies, no analytics or statistics cookies, no social-media plug-ins and no cross-site tracking**, and the Sites and the Portal load no third-party scripts (Section 6).
- The only third party that may set its own cookies is **Stripe**, and only when you leave the Portal to pay or to manage a subscription (Section 7).

---

## 2. Cookies Set by the Portal

The Portal sets the cookies in the table below from its own address, `app.joobq.io`. None of them carries a `Domain` attribute, so your browser sends them only to the Portal and not to other subdomains. All of them are marked **Secure** (sent over HTTPS only) and **HttpOnly** (not readable by page scripts), and all carry a **SameSite** setting. All of them are removed from your browser when they expire, and the sign-in cookie is also removed when you sign out.

| Name | Purpose | Set by | Duration | Type |
|---|---|---|---|---|
| `joobqui.control_session` | Keeps you signed in to the Portal: it identifies your sign-in session so that each request is checked against your account, role and organization. It is issued when you sign in with a password, complete two-factor authentication, turn on two-factor authentication, or finish single sign-on, and it is not your password. | The Portal (`app.joobq.io`) | 1 hour from the moment it is issued (Max-Age 3600 seconds); removed when you sign out | Strictly necessary, first party. Path `/`, Secure, HttpOnly, SameSite=Strict |
| `joobqui.mfa_challenge` | Holds the identifier of a pending two-factor challenge between the moment your organization's single sign-on accepts you and the moment you enter your authenticator or recovery code. Set only when the account has two-factor authentication turned on. | The Portal | 5 minutes (Max-Age 300 seconds) | Strictly necessary, first party. Path `/auth/login/mfa`, Secure, HttpOnly, SameSite=Strict |
| `joobqui.oidc` | Ties a single sign-on attempt to the browser that started it, so that a sign-in callback that arrives in a different browser is refused (the cookie holds a random value; the Portal keeps only a hash of it with the attempt). It is replaced by a removal instruction when the callback arrives. | The Portal | 5 minutes (Max-Age 300 seconds) | Strictly necessary, first party. Path `/auth/oidc`, Secure, HttpOnly, SameSite=Lax (Lax because your identity provider sends your browser back with a normal link navigation) |

The Portal sets these cookies only when you sign in or take part in a sign-in step; just visiting a page of the Sites sets none of them. [PLACEHOLDER: confirm with the hosting provider, Render Services, Inc., whether its load balancers or proxies set any technical cookie on `app.joobq.io` or `joobq.io`; none is set by our own code.]

---

## 3. Browser Storage Used by the Portal Console

The Portal's web console (served from `app.joobq.io`) keeps the following items in your browser. They hold display preferences or short-lived working state, and your browser does not send them to us by itself. The console's scripts read them and may use a stored value, such as the selected organization, in their requests to the Portal. They contain no password, token or other credential.

### 3.1 `localStorage`

| Name | Purpose | Set by | Duration | Type |
|---|---|---|---|---|
| `joobqui.theme` | Your light or dark display choice (the value is `light` or `dark`), so the console opens in the same theme. | The Portal console | Until you clear site data | Preference, first party |
| `nuxt-color-mode` | The colour-mode preference kept by the console's interface library (`dark`, `light` or `system`), so the theme is applied before the page is drawn. | The Portal console | Until you clear site data | Preference, first party |
| `joobqui.sidebar` | Whether you collapsed the console's side navigation (`collapsed` or `expanded`). Written when you toggle it. | The Portal console | Until you clear site data | Preference, first party |
| `joobqui.plan` | The plan you picked on a pricing button of the Sites, which links to the Portal sign-up with a `plan` setting in the address. It lets the checkout preselect that plan after you have verified your email address in a new tab, and it is removed once a checkout starts or your licence is active. It holds a plan identifier only. | The Portal console | Until a checkout starts or your licence becomes active, otherwise until you clear site data | Preference, first party |
| `joobqui.scope.team`, `joobqui.scope.service`, `joobqui.scope.worker` | The team, service and worker filters you selected in the console, so they are still selected on your next visit. Each holds the name or identifier you selected, or an empty value when you cleared the filter. Written when you change the filter. | The Portal console | Until you clear site data | Preference, first party |

### 3.2 `sessionStorage`

| Name | Purpose | Set by | Duration | Type |
|---|---|---|---|---|
| `joobqui.organization` | The identifier of the organization you are working in, so that a page reload in the same tab stays in that organization. The console sends it to the Portal as the `X-Organization-ID` request header. Removed when you sign out. | The Portal console | Until you sign out or close the tab | Strictly necessary, first party |

---

## 4. Browser Storage Used by the Sites

Our own code on the Sites sets **no cookies**. The Sites keep the following items in your browser. Our own scripts write them only when you use a toggle, a language tab or the search; the documentation framework's own items are written when a page first loads or when you use the control. The marketing pages use one; the documentation under `/docs` uses its own theme and search components.

| Name | Where | Purpose | Set by | Duration | Type |
|---|---|---|---|---|---|
| `joobq-theme` (`localStorage`) | Marketing and legal pages | Your light or dark choice (`light` or `dark`). Written when you use the theme toggle. | The Sites | Until you clear site data | Preference, first party |
| `joobq-docs-language` (`localStorage`) | Documentation | The programming language you last picked in a tabbed code sample, so the same language is shown in the other samples. Written when you pick a language tab. | The Sites | Until you clear site data | Preference, first party |
| `vitepress-theme-appearance` (`localStorage`) | Documentation | Your light or dark choice for the documentation, kept by the documentation framework. | The Sites | Until you clear site data | Preference, first party |
| `vitepress:local-search-detailed-list` (`localStorage`) | Documentation | Whether the documentation search shows detailed results. Kept by the documentation framework's search box; the search runs in your browser against a local index and sends no query to us or anyone else. | The Sites | Until you clear site data | Preference, first party |
| `vitepress:local-search-filter` (`sessionStorage`) | Documentation | The text of your last documentation search, so the box shows it again when you reopen it. | The Sites | Until you close the tab | Preference, first party |

The Sites' fonts are served from the Sites themselves, not from a font provider, so fetching them sets no cookie and tells no third party that you visited.

---

## 5. Cookies Set by Your Own JoobQUI Server

If you run the Self-Hosted Software and a user chooses "Sign in with JoobQ" (Section 2.6 of the Terms), **your server**, on **your own domain**, sets the two cookies below. We do not set them and we do not receive them from your browser. When your server needs to know who you are, it sends the access-token value to our license server at `app.joobq.io` over HTTPS to check it and, at sign-out, to revoke it; that exchange, and what we keep from it, is described in Section 1.2(c-bis) of the [Privacy Policy](/privacy).

| Name | Purpose | Set by | Duration | Type |
|---|---|---|---|---|
| `joobqui.saas_state` | An encrypted (sealed) value holding the one-time state and the PKCE code verifier of a "Sign in with JoobQ" attempt, which binds the sign-in to the browser that started it: the callback is accepted only with a matching state, and the verifier is then used to exchange the authorization code. Removed once the callback is processed. | Your JoobQUI server, on your domain | 5 minutes (Max-Age 300 seconds) | Strictly necessary. Path `/api/v1/saas`, Secure, HttpOnly, SameSite=Lax |
| `joobqui.saas` | The access token that the Portal issued for a "Sign in with JoobQ" session, which your server uses to recognize the signed-in person. Removed when the person signs out. | Your JoobQUI server, on your domain | 1 hour (Max-Age 3600 seconds) | Strictly necessary. Path `/`, Secure, HttpOnly, SameSite=Strict |

Your JoobQUI server also sets cookies of its own for its local accounts and single sign-on. You run that server, so what it sets, and the notice you give your own users about it, is for you to decide and describe (Section 3 of the Terms).

---

## 6. What We Do Not Use

The following was checked against the code of the Sites and of the Portal console at the date this policy was last updated. We use:

- **no advertising or retargeting cookies** and no advertising identifiers;
- **no analytics or statistics service**, of ours or of a third party, in the Sites or in the Portal console;
- **no social-media buttons, embedded videos or other third-party widgets** on the Sites or in the Portal console;
- **no third-party scripts, fonts or style sheets**: the pages load their scripts, fonts and styles from our own addresses; and
- **no cross-site tracking, fingerprinting or session replay**.

The servers that deliver the Sites and the Portal, and our hosting provider, keep ordinary technical logs of requests, such as the IP address, the page requested and the time, as Section 1.2(d) of the [Privacy Policy](/privacy) explains. That is a server log and not an item placed on your device.

[PLACEHOLDER: confirm that this statement is still true before publication, and that no tag manager, chat widget, error-monitoring script or similar service has been added to the Sites or the Portal.]

---

## 7. Stripe

Payments are handled by **Stripe**. When you subscribe, or manage or cancel a subscription (Section 4 of the Terms), the Portal sends your browser to a page hosted by Stripe, at `checkout.stripe.com` (checkout) or `billing.stripe.com` (the customer portal), and back. The Portal does not embed Stripe's scripts in its own pages.

Stripe is a third party and an independent provider of those pages. It may set cookies or use similar technologies on its own domains, for example to complete the payment, remember your session, prevent fraud and meet its legal obligations. We do not control them and cannot add to or remove them. Stripe's own privacy and cookie notices describe them and apply to what it does. [PLACEHOLDER: list the Stripe cookies and storage items that checkout and the customer portal set today, their purposes and durations, and the link to Stripe's cookie notice; the code shows only the redirect to those two hosts.]

---

## 8. Your Choices: Blocking and Clearing

You can control items in your browser:

- **Cookies.** Every browser lets you block cookies, delete them, or be asked before they are set; see its help pages. You can also clear the Portal's cookies by signing out, or by deleting the cookies of `app.joobq.io` in your browser.
- **Browser storage.** Clearing site data for `joobq.io` or `app.joobq.io` removes the items in Sections 3 and 4. Closing a tab ends its `sessionStorage`. Private or incognito windows discard all of this when you close them.

What stops working if you do:

| If you | What happens |
|---|---|
| Block or delete the Portal's cookies | You **cannot sign in to the Portal**, or you are signed out at once: the session cookie is how the Portal knows who you are. Two-factor and single-sign-on steps also fail, because they depend on the short-lived cookies in Section 2. |
| Block all site data (cookies and storage) | The Portal console may not load or work correctly. If so, allow cookies and site data for `app.joobq.io`. |
| Clear or block `localStorage` | You lose only your preferences: the theme, the collapsed navigation, the filters and the remembered documentation language are chosen again. A plan picked on the Sites is not preselected at checkout; you can still choose it there. |
| Clear or block `sessionStorage` | The console forgets which organization you had selected in that tab. |

The Sites remain readable if you block everything, because they need no cookie.

---

## 9. Consent

The items in this policy are **strictly necessary** to provide the Portal and keep it secure, or are **preferences** that stay in your own browser and that you ask for by using a toggle or a filter. We set no item for advertising, analytics or any other purpose that needs your permission, so we **do not show a cookie banner** and do not ask for consent to them. [PLACEHOLDER: counsel to confirm for each jurisdiction in which the Sites and the Portal are offered (including the EEA, the United Kingdom and California) that no consent banner is needed for the strictly necessary cookies and for each preference item listed in Sections 2 to 5, and whether the `joobqui.plan` item and the filters in `joobqui.scope.*` are to be treated as strictly necessary or as functional items.]

Our legal bases for the data in these items are those in the Privacy Policy. The "Do Not Track" position is in Section 5.3 of the [Privacy Policy](/privacy).

---

## 10. Changes to This Policy

If we add analytics, advertising, marketing, social-media or other non-essential cookies, tags or browser-storage items to the Sites or the Portal, we will list them here and, where the law requires it, ask for your consent before they are set. [PLACEHOLDER: counsel to decide whether to commit to updating this policy before any such item is added, together with the consent position in Section 9.] If we add or change an item in any other way (for example a new preference, or a different lifetime), we will update the tables above and the "Last updated" date. For a material change we will notify account holders as Section 6 of the [Privacy Policy](/privacy) provides. The current version is always at **joobq.io/cookies**.

---

## 11. Contact

Questions about this policy:

- **{{companyName}}**, {{mailingAddress}}
- Privacy: **[{{privacyEmail}}](mailto:{{privacyEmail}})**
- General legal questions: **[{{contactEmail}}](mailto:{{contactEmail}})**

How we handle personal data is described in the [Privacy Policy](/privacy), and the rules that govern your use of the Paid Services are in the [Terms of Service](/terms).
