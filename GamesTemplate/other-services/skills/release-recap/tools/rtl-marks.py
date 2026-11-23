"""Wrap every Hebrew text block of a Slides deck in RLE...PDF marks (U+202B ... U+202C).

Usage: python -I rtl-marks.py <deckDir>   (the folder that holds project/slides/*.html)
The Slides renderer drops `direction: rtl`; these marks make each Hebrew line RTL anyway, so trailing
punctuation and English terms stay in place. Touches p, h1-h3, td, th that contain Hebrew; never alt text
or the <aside> speaker notes. Safe to run twice (already wrapped blocks are skipped).
"""
import sys,re,glob
RLE,PDF='\u202B','\u202C'
heb=re.compile('[\u0590-\u05FF]')
n=0
for f in glob.glob(sys.argv[1]+'/project/slides/*.html'):
    s=open(f,encoding='utf-8').read()
    body,sep,aside=s.partition('<aside>')
    def wrap(m):
        global n
        tag,attrs,inner=m.group(1),m.group(2),m.group(3)
        if not heb.search(inner) or inner.startswith(RLE): return m.group(0)
        n+=1
        return f'<{tag}{attrs}>{RLE}{inner}{PDF}</{tag}>'
    body=re.sub(r'<(p|h1|h2|h3|td|th)(\b[^>]*)>(.*?)</\1>',wrap,body,flags=re.S)
    open(f,'w',encoding='utf-8',newline='\n').write(body+sep+aside)
print('wrapped',n)
