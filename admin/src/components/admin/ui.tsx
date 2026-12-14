"use client";

import { createContext, useCallback, useContext, useEffect, useEffectEvent, useId, useRef, useState } from "react";
import { AlertTriangle, CheckCircle2, Info, Loader2, X, XCircle } from "lucide-react";

/* ------------------------------------------------------------------ toasts
 * Each kind has its own motion so the message is understood before it is read:
 *   success → icon draws a check and the card settles with a soft bounce
 *   error   → card shakes once (the "no" gesture)
 *   info    → plain fade/slide
 * A thin bar shows how long the toast stays; hovering pauses it.
 */

type ToastKind = "success" | "error" | "info";
interface ToastItem {
  id: number;
  kind: ToastKind;
  message: string;
}

const ToastContext = createContext<(kind: ToastKind, message: string) => void>(() => {});

export function useToast() {
  return useContext(ToastContext);
}

export function ToastProvider({ children }: { children: React.ReactNode }) {
  const [items, setItems] = useState<ToastItem[]>([]);
  const seq = useRef(0);

  const push = useCallback((kind: ToastKind, message: string) => {
    seq.current += 1;
    const id = seq.current;
    setItems((prev) => [...prev.slice(-3), { id, kind, message }]);
  }, []);

  const dismiss = useCallback((id: number) => setItems((prev) => prev.filter((t) => t.id !== id)), []);

  return (
    <ToastContext.Provider value={push}>
      {children}
      <div
        aria-live="polite"
        className="pointer-events-none fixed inset-x-3 bottom-3 z-[80] flex flex-col items-center gap-2 sm:inset-x-auto sm:bottom-6 sm:left-6 sm:items-start"
      >
        {items.map((t) => (
          <ToastCard key={t.id} item={t} onDone={() => dismiss(t.id)} />
        ))}
      </div>
    </ToastContext.Provider>
  );
}

function ToastCard({ item, onDone }: { item: ToastItem; onDone: () => void }) {
  const [paused, setPaused] = useState(false);
  const duration = item.kind === "error" ? 7000 : 4500;
  const remaining = useRef(duration);
  const startedAt = useRef(0);

  useEffect(() => {
    if (paused) return;
    startedAt.current = Date.now();
    const timer = setTimeout(onDone, remaining.current);
    return () => {
      clearTimeout(timer);
      remaining.current -= Date.now() - startedAt.current;
    };
  }, [paused, onDone]);

  const tone =
    item.kind === "success"
      ? "bg-[var(--night)] text-[var(--ivory)]"
      : item.kind === "error"
        ? "bg-[var(--crimson)] text-white"
        : "bg-[var(--slate)] text-[var(--ivory)]";
  const motion = item.kind === "error" ? "fajr-toast-shake" : "fajr-toast-settle";

  return (
    <div
      role={item.kind === "error" ? "alert" : "status"}
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
      className={`pointer-events-auto relative w-full max-w-sm overflow-hidden rounded-[18px] shadow-2xl ${tone} ${motion}`}
    >
      <div className="flex items-start gap-3 px-4 py-3.5">
        <span className="mt-0.5 shrink-0">
          {item.kind === "success" ? (
            <svg viewBox="0 0 24 24" className="h-5 w-5" aria-hidden>
              <circle cx="12" cy="12" r="10" fill="var(--present)" />
              <path d="M7 12.5l3.2 3.2L17 9" fill="none" stroke="var(--night)" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" className="fajr-draw-check" />
            </svg>
          ) : item.kind === "error" ? (
            <XCircle className="h-5 w-5" />
          ) : (
            <Info className="h-5 w-5 text-[var(--amber)]" />
          )}
        </span>
        <p className="flex-1 text-sm font-bold leading-6">{item.message}</p>
        <button type="button" onClick={onDone} aria-label="إغلاق" className="fajr-press -m-1 rounded-full p-1 opacity-70 hover:opacity-100">
          <X className="h-4 w-4" />
        </button>
      </div>
      <div
        className="absolute bottom-0 right-0 h-[3px] bg-white/40"
        style={{ animation: `fajrToastTimer ${duration}ms linear forwards`, animationPlayState: paused ? "paused" : "running" }}
      />
    </div>
  );
}

/* ------------------------------------------------------------------ modal / drawer */

const dialogs: HTMLElement[] = [];
let previousOverflow = "";

export function useDialog(onClose: () => void, open = true) {
  const ref = useRef<HTMLDivElement>(null);
  const close = useEffectEvent(onClose);
  useEffect(() => {
    const node = ref.current;
    if (!open || !node) return;
    const previous = document.activeElement;
    if (!dialogs.length) previousOverflow = document.body.style.overflow;
    dialogs.push(node);
    document.body.style.overflow = "hidden";

    const controls = () => Array.from(node.querySelectorAll<HTMLElement>(
      "button:not(:disabled), input:not(:disabled), textarea:not(:disabled), select:not(:disabled), a[href], [tabindex]"
    )).filter((el) => el.tabIndex >= 0 && el.getClientRects().length > 0);
    const focusFirst = () => (node.querySelector<HTMLElement>("[data-initial-focus]") ?? controls()[0] ?? node).focus();
    const onKey = (event: KeyboardEvent) => {
      if (dialogs.at(-1) !== node || event.defaultPrevented) return;
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopPropagation();
        close();
      } else if (event.key === "Tab") {
        const items = controls();
        const index = items.indexOf(document.activeElement as HTMLElement);
        if (index < 0 || (event.shiftKey ? index === 0 : index === items.length - 1)) {
          event.preventDefault();
          (event.shiftKey ? items.at(-1) ?? node : items[0] ?? node).focus();
        }
      }
    };
    focusFirst();
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("keydown", onKey);
      const top = dialogs.at(-1) === node;
      dialogs.splice(dialogs.indexOf(node), 1);
      if (!dialogs.length) document.body.style.overflow = previousOverflow;
      if (top && previous instanceof HTMLElement && previous.isConnected) previous.focus({ preventScroll: true });
    };
  }, [open]);
  return ref;
}

export function Drawer({
  open,
  title,
  subtitle,
  onClose,
  children,
  footer,
  wide = false,
}: {
  open: boolean;
  title: string;
  subtitle?: string;
  onClose: () => void;
  children: React.ReactNode;
  footer?: React.ReactNode;
  wide?: boolean;
}) {
  const dialog = useDialog(onClose, open);
  const titleId = useId();
  if (!open) return null;
  return (
    <div ref={dialog} tabIndex={-1} className="fixed inset-0 z-[60] flex justify-start" role="dialog" aria-modal="true" aria-labelledby={titleId}>
      <button type="button" aria-label="إغلاق" tabIndex={-1} aria-hidden="true" onClick={onClose} className="fajr-fade-in absolute inset-0 bg-[var(--night)]/55 backdrop-blur-[2px]" />
      <div
        className={`fajr-drawer-enter relative flex h-full w-full flex-col bg-[var(--paper)] shadow-2xl ${wide ? "sm:max-w-3xl" : "sm:max-w-xl"}`}
      >
        <header className="flex items-start justify-between gap-3 border-b border-[var(--border)] bg-[var(--ivory)] px-5 py-4 sm:px-7">
          <div className="min-w-0">
            <h2 id={titleId} className="font-display truncate text-lg text-[var(--night)] sm:text-xl">
              {title}
            </h2>
            {subtitle && <p className="mt-0.5 text-xs text-[var(--dusk)]">{subtitle}</p>}
          </div>
          <button type="button" onClick={onClose} aria-label="إغلاق" className="fajr-press inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-[12px] hover:bg-[var(--sand-panel)]">
            <X className="h-5 w-5" />
          </button>
        </header>
        <div className="flex-1 overflow-y-auto px-5 py-5 sm:px-7">{children}</div>
        {footer && <footer className="border-t border-[var(--border)] bg-[var(--ivory)] px-5 py-3.5 sm:px-7">{footer}</footer>}
      </div>
    </div>
  );
}

/**
 * Confirmation for destructive actions. When `confirmText` is set, the button stays locked
 * until the admin types it exactly (used for deleting mosques and campaigns).
 */
export function ConfirmDialog(props: React.ComponentProps<typeof ConfirmDialogBody>) {
  // Mounted only while open, so the typed confirmation always starts empty.
  return props.open ? <ConfirmDialogBody {...props} /> : null;
}

function ConfirmDialogBody({
  open,
  title,
  body,
  confirmLabel,
  tone = "danger",
  confirmText,
  busy,
  onConfirm,
  onClose,
  children,
}: {
  open: boolean;
  title: string;
  body?: React.ReactNode;
  confirmLabel: string;
  tone?: "danger" | "primary";
  confirmText?: string;
  busy?: boolean;
  onConfirm: (typed: string) => void;
  onClose: () => void;
  children?: React.ReactNode;
}) {
  const dialog = useDialog(onClose, open);
  const [typed, setTyped] = useState("");
  const titleId = useId();
  if (!open) return null;
  const locked = Boolean(confirmText) && typed.trim() !== confirmText?.trim();
  return (
    <div ref={dialog} tabIndex={-1} className="fixed inset-0 z-[70] flex items-end justify-center p-3 sm:items-center" role="alertdialog" aria-modal="true" aria-labelledby={titleId}>
      <button type="button" aria-label="إلغاء" tabIndex={-1} aria-hidden="true" onClick={onClose} className="fajr-fade-in absolute inset-0 bg-[var(--night)]/60 backdrop-blur-[2px]" />
      <div className="fajr-modal-enter relative max-h-[92dvh] w-full max-w-md overflow-y-auto rounded-[24px] bg-[var(--ivory)] p-5 shadow-2xl sm:p-6">
        <div className="flex items-start gap-3">
          <span
            className={`inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-[14px] ${
              tone === "danger" ? "bg-[var(--crimson-soft)] text-[var(--crimson)]" : "bg-[var(--present)] text-[var(--emerald)]"
            }`}
          >
            {tone === "danger" ? <AlertTriangle className="h-5 w-5" /> : <CheckCircle2 className="h-5 w-5" />}
          </span>
          <div className="min-w-0">
            <h2 id={titleId} className="font-display text-lg text-[var(--night)]">
              {title}
            </h2>
            {body && <div className="mt-1.5 text-sm leading-7 text-[var(--dusk)]">{body}</div>}
          </div>
        </div>
        {children && <div className="mt-4">{children}</div>}
        {confirmText && (
          <label className="mt-4 block space-y-1.5">
            <span className="text-xs font-bold text-[var(--night)]">
              للتأكيد اكتب: <span className="rounded bg-[var(--sand-panel)] px-1.5 py-0.5">{confirmText}</span>
            </span>
            <input
              data-initial-focus
              value={typed}
              onChange={(e) => setTyped(e.target.value)}
              className="fajr-input"
              aria-invalid={locked && typed.length > 0}
            />
          </label>
        )}
        <div className="mt-5 flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
          <button type="button" onClick={onClose} className="fajr-btn fajr-btn-ghost">
            إلغاء
          </button>
          <button
            type="button"
            disabled={locked || busy}
            onClick={() => onConfirm(typed)}
            className={`fajr-btn ${tone === "danger" ? "fajr-btn-danger" : "fajr-btn-primary"}`}
          >
            {busy && <Loader2 className="h-4 w-4 animate-spin" />}
            {confirmLabel}
          </button>
        </div>
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ form bits */

export function Field({
  label,
  hint,
  error,
  children,
  className = "",
}: {
  label: string;
  hint?: string;
  error?: string;
  children: React.ReactNode;
  className?: string;
}) {
  return (
    <label className={`block space-y-1.5 ${className}`}>
      <span className="text-xs font-bold text-[var(--night)]">{label}</span>
      {children}
      {error ? (
        <span className="fajr-shake-x block text-[11px] font-bold text-[var(--crimson)]">{error}</span>
      ) : hint ? (
        <span className="block text-[11px] leading-5 text-[var(--dusk)]">{hint}</span>
      ) : null}
    </label>
  );
}

/** Button that shows what is happening: spinner while working, a drawn check when it succeeded. */
export function ActionButton({
  onClick,
  children,
  variant = "primary",
  icon,
  type = "button",
  disabled,
  className = "",
}: {
  onClick?: () => Promise<unknown> | void;
  children: React.ReactNode;
  variant?: "primary" | "ghost" | "danger" | "dark";
  icon?: React.ReactNode;
  type?: "button" | "submit";
  disabled?: boolean;
  className?: string;
}) {
  const [state, setState] = useState<"idle" | "busy" | "done" | "failed">("idle");
  async function run() {
    if (!onClick || state === "busy") return;
    setState("busy");
    try {
      await onClick();
      setState("done");
      setTimeout(() => setState("idle"), 1400);
    } catch {
      setState("failed");
      setTimeout(() => setState("idle"), 900);
    }
  }
  return (
    <button
      type={type}
      onClick={type === "button" ? run : undefined}
      disabled={disabled || state === "busy"}
      aria-busy={state === "busy"}
      className={`fajr-btn fajr-btn-${variant} ${state === "failed" ? "fajr-shake-x" : ""} ${className}`}
    >
      {state === "busy" ? (
        <Loader2 className="h-4 w-4 animate-spin" />
      ) : state === "done" ? (
        <svg viewBox="0 0 24 24" className="h-4 w-4" aria-hidden>
          <path d="M5 12.5l4.2 4.2L19 7" fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" className="fajr-draw-check" />
        </svg>
      ) : (
        icon
      )}
      {children}
    </button>
  );
}

export function Segmented<T extends string>({
  value,
  options,
  onChange,
  ariaLabel,
}: {
  value: T;
  options: { value: T; label: string }[];
  onChange: (v: T) => void;
  ariaLabel: string;
}) {
  const index = Math.max(0, options.findIndex((o) => o.value === value));
  return (
    <div role="radiogroup" aria-label={ariaLabel} className="relative grid rounded-[14px] bg-[var(--sand-panel)] p-1" style={{ gridTemplateColumns: `repeat(${options.length}, minmax(0, 1fr))` }}>
      <span
        aria-hidden
        className="absolute inset-y-1 rounded-[11px] bg-[var(--ivory)] shadow-sm transition-transform duration-300 [transition-timing-function:var(--ease-move)]"
        style={{ width: `calc((100% - 8px) / ${options.length})`, insetInlineStart: 4, transform: `translateX(${-100 * index}%)` }}
      />
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="radio"
          aria-checked={o.value === value}
          onClick={() => onChange(o.value)}
          className={`relative z-10 min-h-10 rounded-[11px] px-2 text-xs font-bold transition-colors ${o.value === value ? "text-[var(--night)]" : "text-[var(--dusk)]"}`}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function Toggle({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      onClick={() => onChange(!checked)}
      className="flex min-h-11 w-full items-center justify-between gap-3 rounded-[14px] bg-[var(--ivory)] px-4 text-sm font-bold text-[var(--night)]"
    >
      {label}
      <span className={`relative h-6 w-11 rounded-full transition-colors duration-200 ${checked ? "bg-[var(--emerald)]" : "bg-[var(--border)]"}`}>
        <span
          className="absolute top-0.5 h-5 w-5 rounded-full bg-white shadow transition-[inset-inline-start] duration-200 [transition-timing-function:var(--ease-move)]"
          style={{ insetInlineStart: checked ? "calc(100% - 22px)" : "2px" }}
        />
      </span>
    </button>
  );
}

export function Skeleton({ className = "" }: { className?: string }) {
  return <div className={`fajr-skeleton rounded-[12px] ${className}`} aria-hidden />;
}

export function EmptyState({ icon, title, body, action }: { icon: React.ReactNode; title: string; body?: string; action?: React.ReactNode }) {
  return (
    <div className="fajr-pop-in flex flex-col items-center justify-center gap-3 rounded-[24px] border border-dashed border-[var(--border)] bg-[var(--ivory)]/60 px-6 py-12 text-center">
      <span className="inline-flex h-14 w-14 items-center justify-center rounded-[18px] bg-[var(--sand-panel)] text-[var(--accent-light)]">{icon}</span>
      <div className="font-display text-lg text-[var(--night)]">{title}</div>
      {body && <p className="max-w-sm text-sm leading-7 text-[var(--dusk)]">{body}</p>}
      {action}
    </div>
  );
}
