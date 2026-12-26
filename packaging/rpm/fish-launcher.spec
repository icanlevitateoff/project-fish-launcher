# Built by packaging/package.sh, which passes launcher_version and launcher_tree (the files to install)
Name:           fish-launcher
Version:        %{launcher_version}
Release:        1
Summary:        Project FISH Launcher for Fortnite private servers
License:        GPL-3.0-or-later
URL:            https://github.com/icanlevitateoff/project-fish-launcher

# The files are already built: no stripping (it breaks fish-legendary) and no generated dependencies
AutoReqProv:    no
%global __os_install_post %{nil}
%global debug_package %{nil}

Requires:       glibc >= 2.34
Requires:       libstdc++
Requires:       libatomic
Requires:       gtk3
Requires:       libglvnd-egl
Requires:       libglvnd-gles
Requires:       xz
Requires:       python3 >= 3.10
Requires:       which
Requires:       /usr/bin/7z
Requires:       xdg-utils
Recommends:     polkit
Recommends:     mesa-dri-drivers(x86-32)
Recommends:     mesa-libGL(x86-32)
# From RPM Fusion
Suggests:       unrar
Suggests:       ffmpeg-free

%description
Plays and hosts Fortnite private servers, running the game through GE-Proton in the Steam Linux Runtime.

%install
cp -a %{launcher_tree}/. %{buildroot}/

%files
%defattr(-,root,root,-)
/opt/fish-launcher
/usr/bin/fish-launcher
/usr/share/applications/fish-launcher.desktop
/usr/share/icons/hicolor/256x256/apps/fish-launcher.png
