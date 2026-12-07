Name:           valinor
Version:        0.0.4
Release:        1%{?dist}
Summary:        Pure Vala/GTK4 multi-engine LLM app powered by Sulimo

License:        GPL-3.0-or-later
URL:            https://github.com/Antux912012/Valinor
Source0:        https://github.com/Antux912012/Valinor/archive/refs/tags/v%{version}.tar.gz#/valinor-%{version}.tar.gz
Source1:        https://github.com/Antux912012/Sulimo/archive/refs/tags/v0.4.0.tar.gz#/sulimo-0.4.0.tar.gz

BuildRequires:  gcc
BuildRequires:  meson >= 0.62.0
BuildRequires:  ninja-build
BuildRequires:  vala >= 0.56
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  vulkan-headers
BuildRequires:  pkgconfig(glib-2.0) >= 2.80
BuildRequires:  pkgconfig(gobject-2.0) >= 2.80
BuildRequires:  pkgconfig(gio-2.0) >= 2.80
BuildRequires:  pkgconfig(gio-unix-2.0) >= 2.80
BuildRequires:  pkgconfig(gtk4) >= 4.18
BuildRequires:  pkgconfig(libadwaita-1) >= 1.8

Requires:       hicolor-icon-theme
Recommends:     mesa-vulkan-drivers

%description
Valinor is a lightweight native GTK4 and Libadwaita desktop application for
local LLM inference, shipping Sulimo as its default zero-overhead engine and
capable of orchestrating multiple external inference backends over lock-free
SPSC shared memory IPC.

%prep
%autosetup -n Valinor-%{version}
rm -rf subprojects/sulimo
mkdir -p subprojects
tar -xzf %{SOURCE1} -C subprojects
mv subprojects/Sulimo-0.4.0 subprojects/sulimo

%build
%meson -Denable_vulkan=true
%meson_build

%install
%meson_install

%check
desktop-file-validate %{buildroot}%{_datadir}/applications/io.github.antux912012.Valinor.desktop

%files
%license LICENSE
%doc README.md
%{_bindir}/valinor
%{_bindir}/sulimo-opt
%{_datadir}/applications/io.github.antux912012.Valinor.desktop
%{_datadir}/metainfo/io.github.antux912012.Valinor.metainfo.xml
%{_datadir}/icons/hicolor/512x512/apps/io.github.antux912012.Valinor.png
%{_datadir}/icons/hicolor/scalable/apps/io.github.antux912012.Valinor.svg

%changelog
* Mon Dec 07 2026 Antonio De Gaetano <antux912012@users.noreply.github.com> - 0.0.4-1
- Valinor 0.0.4: Add session D-Bus slot in Snap packaging for AppArmor strict confinement, plus RPM and AUR packaging
