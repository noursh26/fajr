import "@/components/admin/console.css";
import AdminShell from "@/components/AdminShell";

export const metadata = {
  title: "Fajr Console",
  robots: {
    index: false,
    follow: false,
    nocache: true,
  },
};

export default function InternalConsolePage() {
  return <AdminShell />;
}
