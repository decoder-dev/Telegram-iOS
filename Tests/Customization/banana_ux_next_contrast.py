#!/usr/bin/env python3
"""Portable contrast contracts for tinted ink, shelf labels and the expanded avatar scrim.
Native UIKit colors and rendered contrast are independently covered by LiquidThemeTests and QA.
"""
from pathlib import Path
import colorsys
import itertools
import math
import re

root = Path(__file__).resolve().parents[2]
theme = (root / 'submodules/TelegramPresentationData/Sources/DefaultDarkTintedPresentationTheme.swift').read_text()
profile = (root / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift').read_text()
for role in ('sectionHeaderTextColor: mainFreeTextColor', 'freeTextColor: mainFreeTextColor',
             'itemAccentColor: readableListAccent', 'itemSecondaryTextColor: readableListSecondary',
             'buttonColor: readableBarAccent', 'selectedTextColor: readableBarAccent',
             'inputPlaceholderTextColor: readableSearchSecondary', 'disclosureArrowColor:'):
    assert theme.count(role) >= 2, role
assert theme.count('readableThemeColor(on: listSurface, minimumRatio: 4.5)') >= 6
assert theme.count('readableThemeColor(on: listSurface, minimumRatio: 3.0)') == 2
assert theme.count('unreadBadgeActiveBackgroundColor: accentColor') == 2
assert theme.count('inputClearButtonColor: readableSearchSecondary') == 2

def mix(a,b,t):
    return tuple(x*(1-t)+y*t for x,y in zip(a,b))
def lum(c):
    return sum(w*(x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4) for w,x in zip((.2126,.7152,.0722),c))
def ratio(a,b):
    a,b=lum(a),lum(b)
    return (max(a,b)+.05)/(min(a,b)+.05)
def adjust(ink,alpha,surface,minimum):
    if ratio(mix(surface,ink,alpha),surface)>=minimum:return ink,alpha
    if ratio(ink,surface)>=minimum:return ink,1
    hi,lo=1.,0.
    endpoint=(0,0,0) if lum(surface)>.179 else (1,1,1)
    for _ in range(9): # matches Display/UIKitUtils.swift
        mid=(hi+lo)/2
        if ratio(mix(ink,endpoint,mid),surface)>=minimum:hi=mid
        else:lo=mid
    return mix(ink,endpoint,hi),1
# Neutral Light on the simulator: solid Important text reached 4.47:1 over
# the navigation shadow, despite passing 4.5 on the unshadowed shelf. Check
# the shelf's actual foreground call against that rendered surface variation.
shelf = (root / 'submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2SmartShelf.swift').read_text()
target = re.search(r'let foreground = component\.theme\.list\.itemAccentColor\.readableThemeColor\(on: background, minimumRatio: ([0-9.]+)\)', shelf)
assert target and 'button.setTitleColor(foreground, for: .normal)' in shelf
white = (1.,) * 3
for blue in (238, 239):  # Two measured solid 3x3 glyph samples on #fefefe.
    ink = (0., 114 / 255, blue / 255)
    assert ratio(ink, white) >= 4.5 > ratio(ink, (254 / 255,) * 3)
    adjusted, alpha = adjust(ink, 1., white, float(target.group(1)))
    rendered = tuple(round(channel * 255) / 255 for channel in adjusted)
    assert alpha == 1. and ratio(rendered, (253 / 255,) * 3) >= 4.5

def tint(hsv,h,s,v):
    return colorsys.hsv_to_rgb(*(max(0,min(1,x*y)) for x,y in zip(hsv,(h,s,v))))
for rgb in itertools.product((0,.05,.18,.33,.52,.7,.85,1),repeat=3):
    hue,sat,brightness=colorsys.rgb_to_hsv(*rgb)
    hsv=(hue,sat,max(.18,brightness))
    accent=colorsys.hsv_to_rgb(*hsv)
    main=tint(hsv,1.024,.585,.25)
    additional=tint(hsv,1.024,.573,.18)
    surface=(max(main),)*3
    bar=mix(main,(1,1,1),.1)
    search=mix(bar,(1,1,1),.1)
    secondary=tint(hsv,.956,.17,1)
    free=tint(hsv,1.019,.097,.56)
    nav=tint(hsv,1.019,.109,.59)
    for ink,alpha,bg,required in ((free,1,surface,4.5),(secondary,.72,surface,4.5),(secondary,.5,surface,3),
                                  (accent,1,surface,4.5),(accent,1,bar,4.5),(nav,1,search,4.5)):
        visible,a=adjust(ink,alpha,bg,required)
        assert ratio(mix(bg,visible,a),bg)+1e-9>=required,(rgb,ink,bg,required)
        if bg==surface:
            for actual in (main,additional):
                assert ratio(mix(actual,visible,a),actual)+1e-9>=required,(rgb,actual,required)
# White-on-white worst-case scrim with ordinary sRGB compositing, and stronger
# high-contrast treatment also covers linear-light blending.
assert 'expandedTitleScrimNode.isUserInteractionEnabled = false' in profile
assert 'expandedTitleScrimGradient.colors = [clear, solid, solid, clear]' in profile
assert 'highContrast ? 0.88 : 0.83' in profile
assert 'textMaxY - textMinY' in profile
assert profile.count('expandedTitleScrimNode, alpha: 0.0')==2
assert ratio((1,1,1),(.17,.17,.17))>=4.5
assert 1.05/(.17+.05)>=4.5
assert 1.05/(.12+.05)>=4.5
print('Tinted dark semantic roles, 512 RGB accent combinations, shelf shadow headroom, composited alpha and profile title scrim contracts passed (UIKit/rendering unverified).')
