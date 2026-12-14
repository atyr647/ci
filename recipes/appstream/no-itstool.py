# appstream's data/meson.build: install appstreamcli's own metainfo untranslated instead of merging its translations
# with itstool (a Python tool on libxml2's Python bindings, which nothing else here needs). Fails if the file changed.
import re, sys
p = sys.argv[1]
s = open(p).read()
old = "    output : ['nol10n_withrelinfo_org.freedesktop.appstream.cli.metainfo.xml'],\n    command : [ascli_exe, 'news-to-metainfo', '--limit=6', '@INPUT0@', '@INPUT1@', '@OUTPUT@']\n)\n"
new = "    output : ['org.freedesktop.appstream.cli.metainfo.xml'],\n    command : [ascli_exe, 'news-to-metainfo', '--limit=6', '@INPUT0@', '@INPUT1@', '@OUTPUT@'],\n    install : true,\n    install_dir : metainfo_dir,\n)\n"
assert s.count(old) == 1, "gen-output target changed"
s = s.replace(old, new)
m = re.search(r"metainfo_i18n = i18n\.itstool_join\(.*?\n\)\n", s, re.S)
assert m, "itstool_join block changed"
s = s[:m.start()] + "metainfo_i18n = metainfo_with_relinfo\n" + s[m.end():]
open(p, "w").write(s)
