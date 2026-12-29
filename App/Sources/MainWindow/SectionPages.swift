import Combine

/// What a section of the main window with pages has (#180, ADR-0064): the chosen page, remembered while the app runs, and whether
/// the section is open. It is open exactly while it is chosen and the main window is open (`MainWindowModel` says so, not onAppear
/// and onDisappear, #31). A section says what is alive with a page (`follow`) and what is read as it comes (`show`, `cameBack`).
class SectionPages<Page: Hashable>: ObservableObject {
    @Published private(set) var page: Page
    private(set) var isOpen = false

    init(page: Page) {
        self.page = page
    }

    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        follow()
        if open { show() }
    }

    func choose(_ next: Page) {
        guard next != page else { return }
        page = next
        follow()
        if isOpen { show() }
    }

    /// The window came to the front, or back from another app: what the page shows may have changed meanwhile.
    func cameToFront() {
        guard isOpen else { return }
        cameBack()
    }

    /// Starts or ends what is alive only with a page on screen: after every change of `page` or `isOpen`.
    func follow() {}
    /// The page came on screen.
    func show() {}
    /// The page is on screen and the window came to the front.
    func cameBack() {}
}
