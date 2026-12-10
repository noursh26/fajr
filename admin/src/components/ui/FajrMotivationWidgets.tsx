"use client";

import * as React from "react";
import { Award, Flame, HeartHandshake, Shield, Sparkles } from "lucide-react";

/**
 * Ethical Youth Motivation Tiers (Octalysis White-Hat + Self-Determination Theory):
 * Rewards cumulative approved Fajr days with uplifting companionship titles —
 * zero shaming or punitive resets when a student misses a day.
 */
export interface FajrTier {
  id: string;
  titleAr: string;
  minDays: number;
  maxDays: number | null;
  tagline: string;
}

export const FAJR_TIERS: FajrTier[] = [
  {
    id: "first-light",
    titleAr: "بداية النور",
    minDays: 1,
    maxDays: 6,
    tagline: "أول الخطوات نحو عادة الفجر",
  },
  {
    id: "companion",
    titleAr: "رفيق الفجر",
    minDays: 7,
    maxDays: 13,
    tagline: "أسبوع كامل من المواظبة والرفقة",
  },
  {
    id: "star",
    titleAr: "نجم الفجر",
    minDays: 14,
    maxDays: 29,
    tagline: "إتمام التجربة الميدانية بثبات",
  },
  {
    id: "knight",
    titleAr: "فارس الفجر",
    minDays: 30,
    maxDays: 59,
    tagline: "شهر من التبكير والالتزام الحي",
  },
  {
    id: "guardian",
    titleAr: "حارس الفجر",
    minDays: 60,
    maxDays: null,
    tagline: "قدوة للمسجد ومصدر إلهام للرفاق",
  },
];

export function resolveFajrTier(days: number): FajrTier {
  for (let i = FAJR_TIERS.length - 1; i >= 0; i--) {
    if (days >= FAJR_TIERS[i].minDays) return FAJR_TIERS[i];
  }
  return FAJR_TIERS[0];
}

/**
 * Apple-Fitness-Inspired SVG Dawn Commitment Ring (`stroke-dashoffset` transition).
 * Gives instant visual closure (Zeigarnik Effect) without delaying data legibility.
 */
export function DawnProgressRing({
  progress,
  size = 86,
  strokeWidth = 8,
  label,
  sublabel,
  className = "",
}: {
  progress: number;
  size?: number;
  strokeWidth?: number;
  label: string;
  sublabel?: string;
  className?: string;
}) {
  const clamped = Math.max(0, Math.min(1, progress));
  const radius = (size - strokeWidth) / 2;
  const circumference = 2 * Math.PI * radius;
  const dashOffset = circumference * (1 - clamped);

  return (
    <div
      data-slot="dawn-progress-ring"
      className={`relative inline-flex items-center justify-center ${className}`}
      style={{ width: size, height: size }}
    >
      <svg
        width={size}
        height={size}
        viewBox={`0 0 ${size} ${size}`}
        className="-rotate-90"
        aria-hidden="true"
      >
        <circle
          cx={size / 2}
          cy={size / 2}
          r={radius}
          fill="none"
          stroke="rgba(255, 242, 216, 0.16)"
          strokeWidth={strokeWidth}
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={radius}
          fill="none"
          stroke="var(--amber)"
          strokeWidth={strokeWidth}
          strokeLinecap="round"
          strokeDasharray={circumference}
          strokeDashoffset={dashOffset}
          style={{
            transition: "stroke-dashoffset 520ms var(--ease-enter)",
          }}
        />
      </svg>
      <div className="absolute inset-0 flex flex-col items-center justify-center text-center">
        <span className="tabular-nums font-display text-base leading-none text-[var(--ivory)]">
          {label}
        </span>
        {sublabel && (
          <span className="mt-1 text-[10px] font-medium text-[var(--muted-dark)]">
            {sublabel}
          </span>
        )}
      </div>
    </div>
  );
}

/**
 * Architectural Dawn Campaign & Motivation Banner (uses bespoke dawn-milestone-lantern.png).
 * Summarizes the White-Hat Gamification Loop: Tiers, Early-Bird Bonus, Helper Companionship, & Zero-Shame Freezes.
 */
export function DawnMotivationBanner({
  campaignName,
  todayApproved,
  totalStudents,
  pointsBase = 10,
  pointsEarly = 5,
  pointsHelper = 2,
  maxFreezes = 2,
  className = "",
}: {
  campaignName: string;
  todayApproved: number;
  totalStudents: number;
  pointsBase?: number;
  pointsEarly?: number;
  pointsHelper?: number;
  maxFreezes?: number;
  className?: string;
}) {
  const ratio = totalStudents > 0 ? todayApproved / totalStudents : 0;
  const pct = Math.round(ratio * 100);

  return (
    <section
      data-slot="dawn-motivation-banner"
      className={`fajr-lantern-banner relative overflow-hidden rounded-[24px] p-5 text-[var(--ivory)] sm:p-7 ${className}`}
    >
      <div className="flex flex-col justify-between gap-5 md:flex-row md:items-center md:gap-6">
        <div className="min-w-0 max-w-xl space-y-3">
          <div className="inline-flex flex-wrap items-center gap-2 rounded-full bg-[var(--slate)]/95 px-3 py-1.5 text-[11px] font-bold leading-4 text-[var(--amber)] sm:px-3.5 sm:text-xs">
            <span className="relative flex h-2 w-2 shrink-0">
              <span className="fajr-pulse-ring absolute inline-flex h-full w-full rounded-full bg-[var(--amber)]" />
              <span className="relative inline-flex h-2 w-2 rounded-full bg-[var(--amber)]" />
            </span>
            <span>نظام التحفيز الأخلاقي · رفقة قبل المنافسة</span>
          </div>

          <h2 className="font-display text-2xl leading-snug text-[var(--ivory)] sm:text-3xl">
            على الفجر <span className="text-[var(--amber)]">منلتقي.</span>
          </h2>
          <p className="text-sm leading-7 text-[var(--ivory)]/88">
            {campaignName} — نُكافئ التبكير والرفقة ونحمي استمرارية الطالب بأعذار
            المرض والسفر دون إحراج أو مقارنة علنية مؤذية.
          </p>

          <div className="flex flex-wrap gap-2 pt-1">
            <span className="inline-flex items-center gap-1.5 rounded-full bg-[var(--night)]/85 px-3 py-1.5 text-xs font-bold text-[var(--present)]">
              <Flame className="h-3.5 w-3.5 shrink-0" />
              +{pointsBase} حضور
            </span>
            <span className="inline-flex items-center gap-1.5 rounded-full bg-[var(--night)]/85 px-3 py-1.5 text-xs font-bold text-[var(--amber)]">
              <Sparkles className="h-3.5 w-3.5 shrink-0" />
              +{pointsEarly} تبكير قبل الإقامة
            </span>
            <span className="inline-flex items-center gap-1.5 rounded-full bg-[var(--night)]/85 px-3 py-1.5 text-xs font-bold text-[var(--ivory)]">
              <HeartHandshake className="h-3.5 w-3.5 shrink-0 text-[var(--amber)]" />
              +{pointsHelper} رفيق لطالب بلا هاتف
            </span>
            <span className="inline-flex items-center gap-1.5 rounded-full bg-[var(--night)]/85 px-3 py-1.5 text-xs font-bold text-[var(--muted-dark)]">
              <Shield className="h-3.5 w-3.5 shrink-0 text-[var(--present)]" />
              {maxFreezes} درع عذر/شهر
            </span>
          </div>
        </div>

        {/* Visual Closure Ring */}
        <div className="flex w-full items-center justify-between gap-4 rounded-[20px] border border-[var(--ivory)]/14 bg-[var(--night)]/86 p-4 backdrop-blur-sm md:w-auto md:shrink-0 md:justify-start">
          <DawnProgressRing
            progress={ratio}
            size={78}
            label={`${pct}%`}
            sublabel="حضور اليوم"
            className="shrink-0"
          />
          <div className="min-w-0 space-y-1">
            <div className="flex items-center gap-1.5 text-xs font-bold text-[var(--amber)]">
              <Award className="h-4 w-4 shrink-0" />
              <span>5 مراتب تحفيزية</span>
            </div>
            <div className="text-xs font-semibold text-[var(--ivory)]">
              بداية النور ← حارس الفجر
            </div>
            <div className="tabular-nums text-[11px] text-[var(--muted-dark)]">
              {todayApproved} من {totalStudents} طالب اليوم
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
