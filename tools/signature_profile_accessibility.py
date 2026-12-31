"""Validate actual AXe trees from the existing synthetic Signature profile route.

Shared by the live interaction script and independent immutable archive verifier.
This is not a substitute for physical touches or a VoiceOver traversal recording.
"""
import math


def descendants(tree):
    if isinstance(tree, list):
        for node in tree:
            yield from descendants(node)
    elif isinstance(tree, dict) and tree.get("hidden") is not True:
        yield tree
        yield from descendants(tree.get("children", []))


def identifier(node, value):
    return value in (node.get("AXIdentifier"), node.get("AXUniqueId"))


def has_identifier_prefix(node, prefix):
    return any(str(node.get(key) or "").startswith(prefix)
               for key in ("AXIdentifier", "AXUniqueId"))


def rect(node):
    result = tuple((node.get("frame") or {}).get(k) for k in ("x", "y", "width", "height"))
    if not all(type(v) in (float, int) and math.isfinite(v) for v in result):
        raise ValueError("Malformed actual profile AX rectangle")
    return result


def overlaps(a, b):
    return min(a[0] + a[2], b[0] + b[2]) > max(a[0], b[0]) and min(a[1] + a[3], b[1] + b[3]) > max(a[1], b[1])


def one_target(nodes, viewport, predicate, label, kind="Button"):
    matches = [n for n in nodes if predicate(n)]
    if len(matches) != 1:
        raise ValueError("Expected one actual native profile target: " + label)
    n = matches[0]
    if n.get("type") != kind or n.get("role") != "AX" + kind or n.get("enabled") is not True or not n.get("AXLabel"):
        raise ValueError("Invalid native role/availability: " + label)
    x, y, w, h = rect(n)
    vx, vy, vw, vh = viewport
    if min(w, h) < 44 or not (vx <= x < x+w <= vx+vw+0.5 and vy <= y < y+h <= vy+vh+0.5):
        raise ValueError("Native target below 44pt or outside actual viewport: " + label)
    return n


def actual_viewport(nodes):
    apps = [n for n in nodes if n.get("role") == "AXApplication" and n.get("type") == "Application"]
    if len(apps) != 1:
        raise ValueError("Expected one genuine native application viewport")
    result = rect(apps[0])
    if min(result[2:]) < 44:
        raise ValueError("Invalid native application viewport")
    return result


def verify_profile_surface(tree, *, expanded):
    """The exact same real fixture peer's profile, with stable single controls."""
    nodes = list(descendants(tree))
    viewport = actual_viewport(nodes)
    if any(identifier(n, "gallery.back") for n in nodes):
        raise ValueError("Gallery accessibility remained after returning to profile")

    def label(value):
        return lambda n: n.get("AXLabel") == value
    avatar_id = "profile.photo.expanded" if expanded else "profile.avatar"
    music_id = "PeerInfo.ProfileMusic.Expanded" if expanded else "PeerInfo.ProfileMusic"
    one_target(nodes, viewport, lambda n: identifier(n, avatar_id), avatar_id)
    one_target(nodes, viewport, lambda n: identifier(n, music_id), music_id)
    for action in ("Back", "Edit", "Call", "Video", "Search", "More"):
        one_target(nodes, viewport, label(action), action)
    one_target(nodes, viewport, lambda n: n.get("AXLabel") in ("Mute", "Unmute"), "Mute state")
    tabs = [one_target(nodes, viewport, label(name), name, "RadioButton") for name in ("Media", "Saved")]
    if overlaps(*map(rect, tabs)):
        raise ValueError("Native Media/Saved segment targets overlap")
    if tabs[0].get("AXValue") != 1 or tabs[1].get("AXValue") != 0:
        raise ValueError("Actual original Media selection was not preserved")
    return tabs


def verify_gallery_scope(tree, *, profile_before=None):
    """One actual gallery Back/Share; the covered app controls must be *absent*."""
    nodes = list(descendants(tree))
    viewport = actual_viewport(nodes)
    back = one_target(nodes, viewport, lambda n: identifier(n, "gallery.back"), "gallery.back")
    lone_back = one_target(nodes, viewport, lambda n: n.get("AXLabel") == "Back", "Back")
    if back is not lone_back:
        raise ValueError("Native gallery Back is not the only Back control")
    one_target(nodes, viewport, lambda n: n.get("AXLabel") == "Share", "Share")
    if any(has_identifier_prefix(n, "chat.") or has_identifier_prefix(n, "message.") for n in nodes):
        raise ValueError("Covered chat controls still present in native gallery AX")
    if profile_before is not None:
        verify_profile_surface(profile_before, expanded=True)
        if any(has_identifier_prefix(n, "profile.") or has_identifier_prefix(n, "PeerInfo.ProfileMusic")
               or n.get("AXLabel") in ("Profile Photo", "Call", "Video", "Mute", "Unmute", "Search", "Media", "Saved")
               for n in nodes):
            raise ValueError("Covered profile controls still present in native gallery AX")
        # Edit/More can legitimately be gallery actions on other gallery routes.
        # Compare the actual pre-presentation profile rectangles, not all labels.
        original = [n for n in descendants(profile_before) if n.get("AXLabel") in ("Edit", "More")]
        for n in nodes:
            if n.get("AXLabel") in ("Edit", "More") and any(
                    n.get("AXLabel") == p.get("AXLabel") and overlaps(rect(n), rect(p)) for p in original):
                raise ValueError("Covered profile Edit/More remains in native gallery AX")
    return back
