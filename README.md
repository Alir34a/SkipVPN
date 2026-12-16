<div align="center">

# SkipVPN

**Open specific websites directly through your local internet without turning off your VPN.**

**باز کردن سایت‌های دلخواه (داخلی، بانکی، آموزشی) بدون نیاز به خاموش کردن فیلترشکن و VPN**

[English](#-english-documentation) | [فارسی](#-راهنمای-فارسی)

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-blue?style=flat-square)](https://github.com/Alir34a/SkipVPN/releases)
[![License](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)
[![Release](https://img.shields.io/github/v/release/Alir34a/SkipVPN?style=flat-square)](https://github.com/Alir34a/SkipVPN/releases)

</div>

---

## 🇬🇧 English Documentation

**SkipVPN** is a lightweight, universal **domain-based split tunneling** utility for Windows 10 and Windows 11. Many VPN clients (such as OpenVPN, WireGuard, Cisco AnyConnect, v2rayN, Clash, Cloudflare WARP, etc.) either lack built-in split tunneling or make it difficult to exclude specific websites by domain name.

SkipVPN automatically detects your physical network router (Wi-Fi or Ethernet) and routes your chosen domains directly through your local ISP while keeping all other traffic securely inside your VPN tunnel.

### Key Features
- **Universal VPN Support:** Works alongside virtually any VPN client on Windows (TUN/TAP, WireGuard, OpenVPN, v2ray, Clash, WARP, corporate VPNs).
- **Automatic VPN Detection & Sync:** Automatically applies direct bypass routes as soon as your VPN connects and cleans them up when your VPN disconnects.
- **Zero-Configuration Gateway Detection:** Automatically identifies your physical router's IP address—no manual `ipconfig` lookups needed.
- **Live Routing Dashboard:** Resolves domain IPv4 addresses in real time and verifies whether each website is routed directly or through the VPN.
- **System Tray & Windows Startup:** Minimizes cleanly to the Windows System Tray with optional one-click auto-start on boot.
- **Clean Routing Table Management:** Tracks all added routes in `state.json` so resetting or exiting the app removes every temporary route cleanly.

### Quick Start

#### Option 1: Download Standalone Executable (Recommended)
1. Go to the **[Releases](https://github.com/Alir34a/SkipVPN/releases)** page and download **`SkipVPN.exe`**.
2. Place `SkipVPN.exe` inside a dedicated folder (for example, `C:\SkipVPN\`) and run it as **Administrator**.
3. Enter the website domains you want to exclude from your VPN in the left editor (one per line) and click **Apply Skip Rules**.

#### Option 2: Run from Source
1. Clone or download this repository:
   ```bash
   git clone [https://github.com/Alir34a/SkipVPN.git](https://github.com/Alir34a/SkipVPN.git)
Double-click Start.bat (it automatically requests Administrator privileges and launches SkipVPN.ps1).

How It Works
Windows routes network packets by IP address rather than domain name. When your VPN connects, SkipVPN resolves the IPv4 addresses of the domains listed in bypass.txt and injects high-priority host routes (255.255.255.255, metric 1) pointing directly to your physical router's gateway. When your VPN disconnects or you click Quit & Clean, all temporary routes are removed.

Troubleshooting Note: If your VPN software has a strict Kill Switch or Firewall Lock enabled, disable it so direct local traffic is not blocked by the VPN's firewall rules.

🇮🇷 راهنمای فارسی
SkipVPN یک ابزار سبک، رایگان و متن‌باز برای ویندوز ۱۰ و ۱۱ است که به شما اجازه می‌دهد بدون نیاز به خاموش کردن VPN یا فیلترشکن، سایت‌های دلخواه خود (مانند سایت‌های بانکی، اداری، آموزشی، دیجی‌کالا، آپارات و...) را مستقیماً با اینترنت اصلی و سرعت واقعی باز کنید.

بسیاری از نرم‌افزارهای VPN قابلیت تفکیک ترافیک (Split Tunneling) بر اساس آدرس سایت را ندارند. SkipVPN به صورت خودکار مودم اصلی شما (Wi-Fi یا کابل شبکه) را شناسایی می‌کند و مسیر سایت‌های انتخابی شما را از ترافیک فیلترشکن جدا می‌سازد.

امکانات کلیدی
سازگار با تمام VPNها: بدون وابستگی به نوع فیلترشکن، روی تمام کلاینت‌های ویندوز (OpenVPN، WireGuard، v2rayN، Clash، WARP، Cisco و...) کار می‌کند.

تشخیص هوشمند اتصال و قطع VPN: به محض روشن شدن VPN مسیرهای مستقیم را به صورت خودکار اعمال می‌کند و با خاموش شدن VPN، تنظیمات شبکه را به حالت اول برمی‌گرداند.

بدون نیاز به تنظیمات دستی: آدرس IP مودم و کارت شبکه اصلی را به صورت خودکار تشخیص می‌دهد.

جدول بررسی زنده مسیرها: آی‌پی سایت‌ها را استخراج کرده و به صورت لحظه‌ای نشان می‌دهد که هر سایت از اینترنت مستقیم باز می‌شود یا از VPN.

اجرای بی‌صدا کنار ساعت ویندوز (System Tray): با بستن پنجره، برنامه کنار ساعت ویندوز فعال می‌ماند و با یک تیک می‌تواند هنگام روشن شدن ویندوز به صورت خودکار اجرا شود.

پاک‌سازی کامل جدول مسیریابی: تمام آی‌پی‌های اضافه‌شده را مدیریت می‌کند تا با زدن دکمه Reset یا خروج از برنامه، هیچ تغییر اضافه‌ای در ویندوز باقی نماند.

راهنمای نصب و استفاده
روش اول: دانلود فایل اجرایی آماده (پیشنهادی)
به بخش Releases بروید و فایل SkipVPN.exe را دانلود کنید.

فایل را داخل یک پوشه مشخص (مثلاً C:\SkipVPN\) قرار دهید و اجرا کنید (نیاز به دسترسی Administrator دارد).

در کادر سمت چپ برنامه، آدرس سایت‌هایی که نمی‌خواهید از VPN استفاده کنند را بنویسید (هر سایت در یک خط) و روی دکمه Apply Skip Rules کلیک کنید.

روش دوم: اجرا از طریق سورس کد
فایل‌های مخزن را دانلود یا کلون کنید.

روی فایل Start.bat دابل‌کلیک کنید تا برنامه به صورت خودکار با دسترسی ادمین اجرا شود.

نکات مهم هنگام استفاده
تداخل با Kill Switch: اگر در تنظیمات نرم‌افزار VPN خود گزینه‌ای به نام Kill Switch یا Firewall Lock را فعال کرده‌اید، آن را خاموش کنید؛ زیرا این قابلیت جلوی خروج مستقیم ترافیک از مودم را می‌گیرد.

تغییر آی‌پی سایت‌ها: برخی سایت‌های بزرگ در طول روز آی‌پی خود را تغییر می‌دهند. در صورت نیاز کافی است یک‌بار دکمه Apply Skip Rules را بزنید تا آی‌پی‌های جدید جایگزین شوند.

Keywords & Topics
vpn-bypass split-tunneling windows-vpn bypass-vpn routing-table powershell direct-access skip-vpn domain-routing فیلترشکن دور-زدن-vpn سایت-داخلی