"use client";

import { useEffect, useRef, useState } from "react";
import {
  Buildings, CalendarCheck, ClipboardText, Eye, House, List, Lock, MagnifyingGlass,
  Moon, Plus, PushPin, SealCheck, SidebarSimple, SignOut, Star, Sun, Users, X,
  type Icon,
} from "@phosphor-icons/react";

const menu = [
  ["overview", "الرئيسية", House, "green"],
  ["checkins", "سجلات الحضور", ClipboardText, "green"],
  ["users", "المشرفون والطلاب", Users, "petrol"],
  ["campaigns", "الحملة والأعذار", CalendarCheck, "gold"],
  ["points", "نظام النقاط", Star, "gold"],
  ["transparency", "متابعة المشرفين", Eye, "petrol"],
  ["mosques", "المساجد والمواقيت", Buildings, "green"],
  ["audit", "سجل التدقيق", Lock, "ink"],
] as const;

export type TabId = typeof menu[number][0];
export function currentSection(): TabId {
  return menu.find(([id]) => id === location.hash.slice(1).split("/")[0])?.[0] ?? "overview";
}
export const sectionTitle = (tab: TabId) => tab === "overview" ? "المدير العام" : menu.find(([id]) => tab === id)?.[1];

export function Tile({ icon: Glyph, tone = "ink", small = false, filled = false }: {
  icon: Icon; tone?: string; small?: boolean; filled?: boolean;
}) {
  return <span className={"ui-icontile tone-" + tone + (filled ? " ui-icontile--filled" : "")}
    style={{width: small ? 28 : 44, height: small ? 28 : 44}}>
    <Glyph size={small ? 17 : 24} weight={filled ? "fill" : "regular"}/>
  </span>;
}

type Navigate = (id: TabId, create?: boolean) => void;

export function Destinations({navigate}: {navigate: Navigate}) {
  return <>{[
    {heading: "إدارة المنصّة", links: [6, 2, 3, 4]},
    {heading: "الحضور والمتابعة", links: [1, 5, 7]},
  ].map(group => <section key={group.heading}>
    <h2 className="admin-section__heading">{group.heading}</h2>
    <div className="admin-grid">{group.links.map(i => {
      const [id, label, icon] = menu[i];
      return <button type="button" className="ui-card admin-nav-tile" key={id} onClick={() => navigate(id)}>
        <Tile icon={icon}/><span>{label}</span>
      </button>;
    })}</div>
  </section>)}</>;
}

export function ConsoleNav({active, navigate, logout, name, badges}: {
  active: TabId; navigate: Navigate; logout: () => void; name: string; badges: Partial<Record<TabId, number>>;
}) {
  const [query, search] = useState("");
  const [rail, collapse] = useState(false);
  const [dark, setDark] = useState(false);
  const [pins, setPins] = useState<string[]>([]);
  const dialog = useRef<HTMLDialogElement>(null);

  useEffect(() => {
    const frame = requestAnimationFrame(() => {
      setDark(document.documentElement.dataset.consoleTheme === "dark");
      collapse(localStorage.getItem("console.rail") === "1");
      setPins((localStorage.getItem("console.pins") || "").split(",").filter(Boolean));
    });
    return () => cancelAnimationFrame(frame);
  }, []);
  useEffect(() => { dialog.current?.close(); }, [active]);
  const toggleTheme = () => {
    document.documentElement.dataset.consoleTheme = dark ? "light" : "dark";
    localStorage.setItem("console.theme", dark ? "light" : "dark");
    setDark(!dark);
  };
  const ranked = [...menu].sort(([a],[b]) => Number(pins.includes(b)) - Number(pins.includes(a)));
  const matches = ranked.filter(([,label]) => label.includes(query.trim()));

  function links(mobile: boolean) {
    const compact = !mobile && rail;
    return <>
      <div className="sidebar-heading">
        <a href="#overview" className="sidebar-brand" onClick={() => dialog.current?.close()} aria-label="رجال الفجر">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img alt="" src="/brand/app-icon-48-preview.png"/><span>رجال الفجر</span>
        </a>
        {mobile ? <button className="shell-circle" aria-label="إغلاق" onClick={() => dialog.current?.close()}><X size={20}/></button> :
          <button className="shell-circle" aria-label={rail ? "توسيع القائمة" : "طي القائمة"} onClick={() => {
            collapse(!rail); search(""); localStorage.setItem("console.rail", rail ? "0" : "1");
          }}><SidebarSimple size={20}/></button>}
      </div>
      {!compact && <>
        <div className="sidebar-context"><Tile icon={SealCheck} tone="green"/>
          <div className="sidebar-context__text"><span>{name}</span><small>المدير العام</small></div>
        </div>
        <div className="sidebar-search"><label className="ui-search"><MagnifyingGlass className="ui-search__icon" size={18}/>
          <input type="search" aria-label="بحث في القائمة" placeholder="بحث في القائمة" value={query} onChange={e => search(e.target.value)}/>
        </label></div>
      </>}
      <nav className="sidebar-scroll" id={mobile ? "mobile-sections" : "admin-sidebar-nav"} aria-label="أقسام لوحة الإدارة">
        {!matches.length && <p className="p-3 text-sm">لا توجد نتائج</p>}
        {matches.map(([id,label,icon,tone],i) => {
          const pinned = pins.includes(id);
          return <div key={id}>
            {(!i || pinned !== pins.includes(matches[i-1][0])) && <h2>{pinned ? "المثبّتة" : "إدارة المنصّة"}</h2>}
            <div className="sidebar-row">
              <a href={"#" + id} title={label} aria-label={label} aria-current={active === id ? "page" : undefined}
                onClick={e => {
                  if (e.metaKey || e.ctrlKey || e.shiftKey) return;
                  e.preventDefault(); dialog.current?.close(); search(""); navigate(id);
                }}>
                <Tile icon={icon} small tone={tone} filled={active === id}/><span>{label}</span>
                {!compact && !!badges[id] && <b>{badges[id]}</b>}
              </a>
              {!compact && <button aria-pressed={pinned} aria-label={(pinned ? "إلغاء تثبيت " : "تثبيت ") + label} onClick={() => {
                const next = pinned ? pins.filter(p => p !== id) : [...pins,id];
                localStorage.setItem("console.pins", next.join(",")); setPins(next);
              }}><PushPin size={16} weight={pinned ? "fill" : "regular"}/></button>}
            </div>
          </div>;
        })}
      </nav>
      <div className="sidebar-footer">
        <button className="sidebar-action" onClick={toggleTheme} aria-label="تبديل المظهر"><Tile small icon={dark ? Sun : Moon}/><span>{dark ? "الوضع الفاتح" : "الوضع الداكن"}</span></button>
        <button className="sidebar-action sidebar-action--danger" onClick={logout} aria-label="تسجيل الخروج"><Tile small icon={SignOut} tone="wine"/><span>تسجيل الخروج</span></button>
      </div>
    </>;
  }
  return <>
    <aside className={"sidebar" + (rail ? " sidebar--rail" : "")}>{links(false)}</aside>
    <nav className="tab-dock" aria-label="التنقل السريع">
      <div className="tab-dock__bar">
        {menu.slice(0,3).map(([id,,Glyph], i) => <button key={id} className="tab-dock__item" onClick={() => navigate(id)} aria-current={active === id ? "page" : undefined}>
          {active === id && <span className="tab-dock__selection"/>}
          <span className="tab-dock__icon"><Glyph size={24} weight={active === id ? "fill" : "regular"}/></span>
          <span className="tab-dock__label">{["الرئيسية","الحضور","الطلاب"][i]}</span>
        </button>)}
        <button className="tab-dock__item" aria-controls="mobile-sections" onClick={() => dialog.current?.showModal()}>
          {!menu.slice(0,3).some(([id]) => active === id) && <span className="tab-dock__selection"/>}
          <span className="tab-dock__icon"><List size={24}/></span><span className="tab-dock__label">المزيد</span>
        </button>
      </div>
      <button className="tab-dock__add" aria-label="إضافة مسجد" onClick={() => navigate("mosques",true)}><Plus size={27}/></button>
    </nav>
    <dialog ref={dialog} className="mobile-menu" aria-label="المزيد" onClose={() => search("")}>{links(true)}</dialog>
  </>;
}
