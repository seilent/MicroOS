import os

LIMIT = 1 << 20
COUNT = 64


def library_paths(steam_root, deadline=None):
    paths = [steam_root.rstrip("/")]
    try:
        data, _ = vdf.read(f"{paths[0]}/steamapps/libraryfolders.vdf", LIMIT, deadline)
    except FileNotFoundError:
        return paths
    folders = vdf.get(vdf.loads(data.decode("utf-8", "replace"), deadline), "libraryfolders")
    if isinstance(folders, dict):
        seen = set(paths)
        for entry in folders.values():
            vdf.check(deadline)
            p = vdf.get(entry, "path")
            if isinstance(p, str) and p.startswith("/") and p.rstrip("/") not in seen:
                seen.add(p.rstrip("/"))
                paths.append(p.rstrip("/"))
                if len(paths) == COUNT:
                    break
    return paths


def app_manifest(paths, appid):
    for p in paths:
        f = f"{p}/steamapps/appmanifest_{appid}.acf"
        if os.path.lexists(f):
            return f
    return None


def installed_branch(path, deadline=None):
    data, _ = vdf.read(path, LIMIT, deadline)
    state = vdf.get(vdf.loads(data.decode("utf-8", "replace"), deadline), "AppState")
    key = vdf.get(vdf.get(state, "MountedConfig"), "BetaKey")
    return key if isinstance(key, str) else ""


def libraries_naming(steam_root, appid, deadline=None):
    present, absent = [], []
    try:
        data, _ = vdf.read(f"{steam_root}/steamapps/libraryfolders.vdf", LIMIT, deadline)
    except FileNotFoundError:
        return present, absent
    folders = vdf.get(vdf.loads(data.decode("utf-8", "replace"), deadline), "libraryfolders")
    if not isinstance(folders, dict):
        raise vdf.Error("libraryfolders is not a block")
    for entry in folders.values():
        apps = vdf.get(entry, "apps", {})
        if not isinstance(apps, dict):
            raise vdf.Error("apps is not a block")
        if str(appid) in apps:
            path = vdf.get(entry, "path")
            there = isinstance(path, str) and os.path.isdir(f"{path}/steamapps")
            (present if there else absent).append(path)
    return present, absent
