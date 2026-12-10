import type { Metadata } from "next";
import { IBM_Plex_Mono, IBM_Plex_Sans_Arabic } from "next/font/google";
import "./globals.css";

const arabicSans = IBM_Plex_Sans_Arabic({
  variable: "--font-arabic",
  subsets: ["arabic", "latin"],
  weight: ["400", "500", "600", "700"],
});

const plexMono = IBM_Plex_Mono({
  variable: "--font-mono",
  subsets: ["latin"],
  weight: ["400", "500", "600"],
});

export const metadata: Metadata = {
  title: "رجال الفجر — لوحة التحكم والرقابة اللامركزية",
  description:
    "لوحة إدارة نظام رجال الفجر للتحقق الأوفلاين واللامركزي، إدارة الثقة المطلقة، شفافية المشرفين، وسجل التدقيق ما بعد الكمي.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html
      lang="ar"
      dir="rtl"
      className={`${arabicSans.variable} ${plexMono.variable} h-full antialiased`}
    >
      <body className="min-h-full bg-[var(--canvas)] text-[var(--ink)] font-sans selection:bg-[var(--gold-soft)]">
        {children}
      </body>
    </html>
  );
}
