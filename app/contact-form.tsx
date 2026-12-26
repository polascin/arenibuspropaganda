"use client";

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { fieldFocusClass, proseLinkClass } from "./link-styles";

const CONTACT_MAILTO = "mailto:arenibus@polascin.net";
const FORMSPREE_ENDPOINT = "https://formspree.io/f/mvzebqzj";
const fieldClass = `w-full px-4 py-3 border border-border rounded-lg ${fieldFocusClass} bg-surface text-foreground transition-shadow disabled:opacity-70`;

const subscribeToHydration = () => () => {};
const clientIsReady = () => true;
const serverIsReady = () => false;

function buildMailto(name: string, email: string, message: string) {
  const subject = encodeURIComponent("Správa z webu Arenibus");
  const body = encodeURIComponent(`Meno: ${name}\nE-mail: ${email}\n\n${message}`);
  return `${CONTACT_MAILTO}?subject=${subject}&body=${body}`;
}

export default function ContactForm() {
  // Keep the native form inactive until React can intercept submission.
  const canSubmit = useSyncExternalStore(subscribeToHydration, clientIsReady, serverIsReady);
  const [formStatus, setFormStatus] = useState<"idle" | "submitting" | "success" | "error">("idle");
  const [fallbackMailto, setFallbackMailto] = useState(CONTACT_MAILTO);
  const statusRef = useRef<HTMLParagraphElement>(null);

  useEffect(() => {
    if (formStatus !== "success" && formStatus !== "error") return;
    statusRef.current?.focus();
  }, [formStatus]);

  const handleContactSubmit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    setFormStatus("submitting");

    const form = e.currentTarget;
    const formData = new FormData(form);
    const name = String(formData.get("name") ?? "").trim();
    const email = String(formData.get("email") ?? "").trim();
    const message = String(formData.get("message") ?? "").trim();
    const mailto = buildMailto(name, email, message);
    setFallbackMailto(mailto);

    try {
      const response = await fetch(FORMSPREE_ENDPOINT, {
        method: "POST",
        body: formData,
        headers: {
          Accept: "application/json",
        },
      });

      if (response.ok) {
        setFormStatus("success");
        form.reset();
        return;
      }
    } catch {
      // Parent-host CSP may block Formspree; fall through to the mailto fallback.
    }

    setFormStatus("error");
  };

  return (
    <form
      onSubmit={handleContactSubmit}
      className="space-y-4"
      aria-label="Kontaktný formulár"
      aria-busy={formStatus === "submitting"}
    >
      <noscript>
        <p className="text-sm text-foreground-2">
          Bez JavaScriptu nám napíšte na{" "}
          <a href={CONTACT_MAILTO} className={proseLinkClass}>
            arenibus@polascin.net
          </a>
          .
        </p>
      </noscript>
      <fieldset disabled={!canSubmit || formStatus === "submitting"} className="space-y-4 border-0 p-0 m-0 min-w-0">
      <legend className="sr-only">Kontaktné údaje</legend>
      <div>
        <label htmlFor="contact-name" className="block text-sm font-medium text-foreground-2 mb-1">Vaše meno</label>
        <input
          id="contact-name"
          type="text"
          name="name"
          autoComplete="name"
          autoCapitalize="words"
          enterKeyHint="next"
          placeholder="Vaše meno"
          required
          maxLength={200}
          className={fieldClass}
        />
      </div>
      <div>
        <label htmlFor="contact-email" className="block text-sm font-medium text-foreground-2 mb-1">Váš e-mail</label>
        <input
          id="contact-email"
          type="email"
          name="email"
          autoComplete="email"
          inputMode="email"
          enterKeyHint="next"
          placeholder="vas@email.sk"
          required
          maxLength={254}
          className={fieldClass}
        />
      </div>
      <div>
        <label htmlFor="contact-message" className="block text-sm font-medium text-foreground-2 mb-1">Vaša správa</label>
        <textarea
          id="contact-message"
          name="message"
          placeholder="Vaša správa"
          rows={4}
          required
          maxLength={5000}
          autoComplete="off"
          enterKeyHint="send"
          className={fieldClass}
        ></textarea>
      </div>
      </fieldset>
      <input
        type="text"
        name="_gotcha"
        tabIndex={-1}
        autoComplete="off"
        aria-hidden="true"
        hidden
        className="hidden"
      />
      <button
        type="submit"
        disabled={!canSubmit || formStatus === "submitting"}
        className="btn-primary w-full px-6 py-3 bg-brand text-brand-text rounded-lg font-semibold hover:bg-brand-strong disabled:opacity-70 disabled:cursor-not-allowed disabled:transform-none"
      >
        {formStatus === "submitting" ? "Odosielam správu" : "Odoslať správu"}
      </button>
      <p
        ref={statusRef}
        tabIndex={formStatus === "success" || formStatus === "error" ? -1 : undefined}
        role={formStatus === "error" ? "alert" : "status"}
        aria-live={formStatus === "error" ? "assertive" : "polite"}
        className={
          formStatus === "success"
            ? "text-ok font-medium text-center outline-none"
            : formStatus === "error"
              ? "text-danger font-medium text-center outline-none"
              : "sr-only"
        }
      >
        {formStatus === "submitting" && "Odosielam správu."}
        {formStatus === "success" && "Správa bola úspešne odoslaná. Čoskoro sa vám ozveme."}
        {formStatus === "error" && (
          <>
            Správu sa nepodarilo odoslať cez formulár. Napíšte nám na{" "}
            <a
              href={CONTACT_MAILTO}
              onClick={(event) => {
                if (fallbackMailto !== CONTACT_MAILTO) {
                  event.preventDefault();
                  window.location.href = fallbackMailto;
                }
              }}
              className={proseLinkClass}
            >
              arenibus@polascin.net
            </a>
            .
          </>
        )}
      </p>
    </form>
  );
}
