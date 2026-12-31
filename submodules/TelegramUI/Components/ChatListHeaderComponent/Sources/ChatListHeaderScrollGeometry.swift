import Foundation

struct ChatListHeaderScrollGeometry {
    let offset: CGFloat
    let largeTitleHeight: CGFloat
    let searchHeight: CGFloat
    var allowsStoriesExpansion: Bool = false

    var scrollHeight: CGFloat {
        return self.largeTitleHeight + self.searchHeight
    }

    var clippedOffset: CGFloat {
        return min(self.scrollHeight, self.allowsStoriesExpansion ? self.offset : max(0.0, self.offset))
    }

    var titleOffset: CGFloat {
        return min(self.largeTitleHeight, max(0.0, self.offset))
    }

    var searchOffset: CGFloat {
        return min(self.searchHeight, max(0.0, self.offset - self.largeTitleHeight))
    }

    var snappingOffset: CGFloat? {
        if self.offset > 0.0 && self.offset < self.largeTitleHeight {
            return self.offset < self.largeTitleHeight * 0.5 ? 0.0 : self.largeTitleHeight
        }
        if self.offset > self.largeTitleHeight && self.offset < self.scrollHeight {
            return self.searchOffset < self.searchHeight * 0.5 ? self.largeTitleHeight : self.scrollHeight
        }
        return nil
    }

    var titleFraction: CGFloat {
        guard self.largeTitleHeight > 0.0 else {
            return 0.0
        }
        return 1.0 - self.titleOffset / self.largeTitleHeight
    }

    // While folding, the backing node stays 44pt tall even if its painted
    // field is clipped or fully hidden underneath a header panel. Expose an
    // actual full target, not that stale frame. The active editor is separate.
    func exposesSearchControl(enabled: Bool, activeSearchIsExternal: Bool?) -> Bool {
        guard enabled, self.searchHeight > 0.0 else { return false }
        if let activeSearchIsExternal { return !activeSearchIsExternal }
        return self.searchOffset == 0.0
    }

    var searchFraction: CGFloat {
        guard self.searchHeight > 0.0 else {
            return 1.0
        }
        return 1.0 - self.searchOffset / self.searchHeight
    }
}
