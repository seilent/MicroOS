from . import appinfo, compat, config, libraries, licensecache, lossless, packageinfo, vdf

for _m in (appinfo, compat, config, libraries, licensecache, lossless, packageinfo):
    _m.vdf = vdf
del _m
