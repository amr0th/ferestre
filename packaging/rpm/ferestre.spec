# Ferestre from its release tarball, for Fedora and other RPM distributions.
#
# The tarball is what the release workflow builds on ubuntu-24.04 and already
# has the installed layout (usr/bin, usr/lib/ferestre with the bundled Xodus
# client, scripts and recipes), so this package only repackages it; nothing is
# compiled. The runtime is not packaged: the launcher downloads it and checks
# its signature (`ferestre install-runtime`, or the window on first start).
#
#   packaging/rpm/build-rpm.sh <ferestre-VERSION-x86_64.tar.zst> [out dir]

%global app_id io.github.amr0th.ferestre
# Prebuilt Rust binaries: there is nothing to strip or split out.
%global debug_package %{nil}
%global __strip /bin/true
%global _build_id_links none

Name:           ferestre
Version:        %{?ferestre_version}%{!?ferestre_version:0.1.34}
Release:        1%{?dist}
Summary:        Launcher for Xbox PC and Game Pass games on Linux
# The launcher is MIT; the bundled Xodus client is GPL-3.0-only (see NOTICE).
License:        MIT AND GPL-3.0-only
URL:            https://github.com/amr0th/ferestre
Source0:        %{url}/releases/download/v%{version}/ferestre-%{version}-x86_64.tar.zst
ExclusiveArch:  x86_64

# The client and launcher are found by path, not as libraries.
AutoProv:       no
Requires:       bash
# fix-xcurl.sh downloads and unpacks the official curl build and compares
# the DLLs' tables with python3.
Requires:       curl
Requires:       unzip
Requires:       python3
# Private executable views use unshare, mount and umount.
Requires:       util-linux
# gtk4 and libadwaita, for ferestre-gui, come from the binaries' own
# library requirements.
Requires:       hicolor-icon-theme
# The performance overlay (FERESTRE_OVERLAY).
Recommends:     mangohud

%description
Ferestre installs and starts Xbox PC and Game Pass games on Linux with a
patched Proton runtime. It signs in with a Microsoft account, downloads and
decrypts the game, and keeps a launch recipe per title. This package includes
the Xodus client it uses for sign-in, licenses and downloads.

%prep
%setup -q -n ferestre-%{version}

%build
# Nothing to build: the tarball holds release binaries.

%install
cp -a usr %{buildroot}/
# Packaged licences and docs go where rpm expects them.
rm -rf %{buildroot}%{_datadir}/licenses %{buildroot}%{_docdir}/ferestre

%files
%license usr/share/licenses/ferestre/*
%doc usr/share/doc/ferestre/*
%{_bindir}/ferestre
%{_bindir}/ferestre-gui
%{_prefix}/lib/ferestre/
%{_datadir}/applications/%{app_id}.desktop
%{_datadir}/metainfo/%{app_id}.metainfo.xml
%{_datadir}/icons/hicolor/*/apps/%{app_id}.*

%changelog
* Sun Dec 13 2026 amr0th <5495537+amr0th@users.noreply.github.com> - 0.1.34-1
- Ferestre 0.1.34: launcher updates come from this project's releases and
  the runtime from the original project's.

* Sun Dec 13 2026 amr0th <5495537+amr0th@users.noreply.github.com> - 0.1.33-1
- Ferestre 0.1.33: upstream 0.1.32 merged; FSR 4 with any runtime, a
  performance overlay, and display and upscaling settings for all games.

* Thu Dec 03 2026 amr0th <5495537+amr0th@users.noreply.github.com> - 0.1.31-1
- Ferestre 0.1.31: saves are kept in the prefix again.

* Thu Dec 03 2026 amr0th <5495537+amr0th@users.noreply.github.com> - 0.1.30-1
- Ferestre 0.1.30: upload a title's saves to its Xbox cloud.

* Thu Dec 03 2026 amr0th <5495537+amr0th@users.noreply.github.com> - 0.1.29-1
- First RPM package, from the 0.1.29 release tarball.
