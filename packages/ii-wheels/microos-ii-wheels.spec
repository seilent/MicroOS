%{!?snapdate:%{error:snapdate is not defined}}
%{!?myc_version:%{error:myc_version is not defined}}
%{!?click_version:%{error:click_version is not defined}}
%{!?loguru_version:%{error:loguru_version is not defined}}
%{!?tqdm_version:%{error:tqdm_version is not defined}}
%global debug_package %{nil}

Name:           microos-ii-wheels
Version:        0^%{snapdate}
Release:        1%{?dist}.microos
Summary:        Python wheels for the Y700 illogical-impulse venv
License:        MIT AND Apache-2.0 AND BSD-3-Clause AND (MIT OR Unlicense) AND MPL-2.0
URL:            https://github.com/seilent/MicroOS
Source0:        materialyoucolor-%{myc_version}.tar.gz
Source1:        click-%{click_version}-py3-none-any.whl
Source2:        loguru-%{loguru_version}-py3-none-any.whl
Source3:        tqdm-%{tqdm_version}-py3-none-any.whl
Source4:        loguru-LICENSE
Source5:        material-color-utilities-LICENSE
Source6:        pybind11-LICENSE
Vendor:         MicroOS
BuildRequires:  gcc-c++
BuildRequires:  python3-devel
BuildRequires:  python3-pip
BuildRequires:  python3-setuptools
BuildRequires:  python3-pillow

%description
The materialyoucolor, click, loguru and tqdm wheels the Y700 image installs
into the illogical-impulse venv, with a hashed requirements file.

%prep
%setup -q -c -T
tar -xzf %{SOURCE0} --strip-components=1 materialyoucolor-%{myc_version}/LICENSE
mv LICENSE materialyoucolor-LICENSE
python3 - %{SOURCE1} click-%{click_version}.dist-info/licenses/LICENSE.txt click-LICENSE.txt \
  %{SOURCE3} tqdm-%{tqdm_version}.dist-info/LICENCE tqdm-LICENCE <<'PY'
import sys, zipfile
a = sys.argv[1:]
for whl, member, out in zip(a[0::3], a[1::3], a[2::3]):
    with zipfile.ZipFile(whl) as z, open(out, "wb") as f:
        f.write(z.read(member))
PY
cp %{SOURCE4} %{SOURCE5} %{SOURCE6} .

%build
python3 -m pip wheel --no-deps --no-build-isolation --no-index --wheel-dir dist %{SOURCE0}
cp %{SOURCE1} %{SOURCE2} %{SOURCE3} dist/

%check
python3 -m venv --system-site-packages --without-pip v
v/bin/python -m pip install --no-index --no-deps --no-cache-dir dist/*.whl
v/bin/python - <<'PY'
import click, loguru, tqdm
from PIL import Image
from materialyoucolor.quantize import QuantizeCelebi
from materialyoucolor.score.score import Score
im = Image.new("RGB", (64, 64), (32, 96, 160))
im.paste((200, 120, 40), (0, 0, 32, 64))
q = QuantizeCelebi(list(im.getdata()), 128)
assert len(q) >= 2, q
assert Score.score(q)
PY

%install
install -d %{buildroot}%{_datadir}/microos/ii-wheels
install -m 644 dist/*.whl %{buildroot}%{_datadir}/microos/ii-wheels/
python3 - %{buildroot}%{_datadir}/microos/ii-wheels <<'PY'
import hashlib, pathlib, sys
d = pathlib.Path(sys.argv[1])
lines = []
for w in sorted(d.glob("*.whl")):
    name, version = w.name.split("-")[:2]
    lines.append(f"{name}=={version} --hash=sha256:{hashlib.sha256(w.read_bytes()).hexdigest()}\n")
(d / "ii-venv.txt").write_text("".join(lines))
PY

%files
%license materialyoucolor-LICENSE material-color-utilities-LICENSE pybind11-LICENSE click-LICENSE.txt loguru-LICENSE tqdm-LICENCE
%{_datadir}/microos/ii-wheels/
