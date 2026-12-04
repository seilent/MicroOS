%{!?commit:%{error:commit is not defined}}
%global debug_package %{nil}

Name:           matugen
Version:        4.2.0
Release:        1%{?dist}.microos
Summary:        Material You color schemes rendered into templates
License:        GPL-2.0-or-later
URL:            https://github.com/InioX/matugen
Source0:        %{url}/archive/%{commit}/%{name}-%{commit}.tar.gz
Source1:        %{name}-%{version}-vendor.tar.zst
Vendor:         MicroOS
BuildRequires:  cargo
BuildRequires:  rust

%description
matugen from InioX: Material You color schemes from an image or a color,
rendered into templates.

%prep
%autosetup -n %{name}-%{commit} -a 1

%build
%ifarch aarch64
export RUSTFLAGS="${RUSTFLAGS:-} -Ctarget-feature=+fp16,+dotprod,+rcpc"
%endif
cargo build --release --offline --frozen

%check
%ifarch aarch64
export RUSTFLAGS="${RUSTFLAGS:-} -Ctarget-feature=+fp16,+dotprod,+rcpc"
%endif
cargo test --release --offline --frozen
[ "$(target/release/matugen --version)" = "matugen %{version}" ]
mkdir t
printf '%s\n' '{{colors.primary.default.hex}} {{colors.surface.dark.hex_stripped}} {{colors.primary.light.red}}' > t/in
printf '[config]\nversion_check = false\n[templates.t]\ninput_path = "%s/t/in"\noutput_path = "%s/t/out"\n' "$PWD" "$PWD" > t/config.toml
target/release/matugen --source-color-index 0 -c t/config.toml color hex '#4285f4' --mode dark --type scheme-tonal-spot
grep -Eqx '#[0-9a-fA-F]{6} [0-9a-fA-F]{6} [0-9]{1,3}' t/out

%install
install -D -m 755 target/release/matugen %{buildroot}%{_bindir}/matugen

%files
%license LICENSE
%{_bindir}/matugen
