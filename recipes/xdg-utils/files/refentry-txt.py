#!/usr/bin/env python3
# refentry-txt.py DESC.xml > NAME.txt: the plain text xmlto's "txt" makes from an xdg-utils DocBook page (Name,
# Synopsis, then each section under its title, paragraphs filled at 76 columns and indented), which the scripts' --help
# and --manual print. Written for Ribbon so xdg-utils is built without xmlto, its stylesheets and a text browser.
import re, sys, textwrap
import xml.etree.ElementTree as ET

WIDTH = 76

def text(e):
    # an element's words, inline markup flattened (quote gets quotation marks)
    out = []
    def walk(x):
        if x.tag == 'quote':
            out.append('"')
        if x.text:
            out.append(x.text)
        for c in x:
            walk(c)
            if c.tail:
                out.append(c.tail)
        if x.tag == 'quote':
            out.append('"')
    walk(e)
    return re.sub(r'\s+', ' ', ''.join(out)).strip()

def fill(s, indent):
    return textwrap.fill(s, WIDTH, initial_indent=indent, subsequent_indent=indent, break_on_hyphens=False)

def synopsis(cmd):
    # cmdsynopsis: the command, then its arguments and groups ({a | b} required, [a] optional)
    parts = []
    for c in cmd:
        if c.tag == 'command':
            parts.append(text(c))
        elif c.tag == 'arg':
            parts.append(arg(c))
        elif c.tag == 'group':
            parts.append(group(c))
    return ' '.join(p for p in parts if p)

def arg(a):
    # its own words and its children's in order (an option, its value, a nested argument or group)
    bits = [a.text or '']
    for c in a:
        bits.append(group(c) if c.tag == 'group' else arg(c) if c.tag == 'arg' else text(c))
        bits.append(c.tail or '')
    inner = re.sub(r'\s+', ' ', ' '.join(bits)).strip()
    rep = '...' if a.get('rep') == 'repeat' else ''
    ch = a.get('choice', 'opt')
    return ('[%s]' % inner if ch == 'opt' else '{%s}' % inner if ch == 'req' else inner) + rep

def group(g):
    inner = ' | '.join(arg(c) for c in g if c.tag == 'arg')
    ch = g.get('choice', 'opt')
    return '[%s]' % inner if ch == 'opt' else '{%s}' % inner if ch == 'req' else inner

def block(e, indent, out):
    # the block-level children of a section
    for c in e:
        if c.tag == 'title':
            continue
        if c.tag == 'para':
            out.append(fill(text(c), indent)); out.append('')
        elif c.tag in ('programlisting', 'screen', 'literallayout'):
            for line in (c.text or '').strip('\n').split('\n'):
                out.append(indent + '  ' + line.rstrip())
            out.append('')
        elif c.tag == 'itemizedlist':
            for li in c.findall('listitem'):
                sub = []
                block(li, indent + '    ', sub)
                if sub:
                    sub[0] = indent + '  * ' + sub[0][len(indent) + 4:]
                out.extend(sub)
        elif c.tag == 'variablelist':
            for v in c.findall('varlistentry'):
                out.append(indent + ', '.join(text(t) for t in v.findall('term')))
                out.append('')
                li = v.find('listitem')
                if li is not None:
                    block(li, indent + '    ', out)
        elif c.tag in ('refsect2', 'refsect3', 'section'):
            t = c.find('title')
            if t is not None:
                out.append(indent + text(t)); out.append('')
            block(c, indent + '  ', out)
        elif c.tag == 'simplelist':
            out.append(fill(', '.join(text(m) for m in c.findall('member')), indent)); out.append('')
        else:
            s = text(c)
            if s:
                out.append(fill(s, indent)); out.append('')

def main(path):
    src = open(path, encoding='utf-8').read()
    src = re.sub(r'<!DOCTYPE.*?\]>', '', src, flags=re.S)   # the DTD is not fetched; the pages use only XML's own entities
    root = ET.fromstring(src)
    out = ['Name', '']
    nd = root.find('refnamediv')
    out.append(fill('%s - %s' % (', '.join(text(n) for n in nd.findall('refname')), text(nd.find('refpurpose'))), '   '))
    out.append('')
    sd = root.find('refsynopsisdiv')
    if sd is not None:
        out.append('Synopsis'); out.append('')
        for cmd in sd.findall('cmdsynopsis'):
            out.append(fill(synopsis(cmd), '   ')); out.append('')
    for sect in root.findall('refsect1'):
        out.append(text(sect.find('title'))); out.append('')
        block(sect, '   ', out)
    sys.stdout.write('\n'.join(out).rstrip('\n') + '\n')

main(sys.argv[1])
