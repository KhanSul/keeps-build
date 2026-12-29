import XCTest

/// Drives the real app. YouTube is replaced by stub.py, which behaves the same way, including refusing some sessions.
final class KeepsTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() { continueAfterFailure = true }

    /// keepsong003 is left out, so the copied-link test has something new to save.
    func launch(look: String, songs: [Int] = [1, 2, 4, 5, 6, 7, 8], taste: Bool = false) {
        app = XCUIApplication()
        app.launchEnvironment = ["KEEPS_YT": "http://localhost:8799", "KEEPS_SONGS": songs.map { "keepsong00\($0)" }.joined(separator: ","),
                                 "KEEPS_LOOK": look, "KEEPS_LISTS": "Night drive,Melancholia,Gym,Kitchen,Slow mornings,Old favorites,Rain,Sunday"]
        if taste { app.launchEnvironment["KEEPS_TASTE"] = "1" }
        app.launch()
    }

    override func tearDown() { shot("end-" + name.filter(\.isLetter)) }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    func tab(_ n: String) { app.tabBars.buttons[n].firstMatch.tap(); sleep(1) }
    func any(_ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
    var heart: XCUIElement { app.buttons.matching(identifier: "heart").allElementsBoundByIndex.last { $0.isHittable && $0.frame.midY > 120 && $0.frame.midY < 620 }! }

    /// Every song arrives, although some sessions are refused, one download is cut off once and one is slow.
    func waitForSongs(_ count: String = "([789]|10) songs") {
        tab("Library")
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "(Songs, )?" + count)).firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 150), "all songs download by themselves")
    }
    func openSongs() { tab("Library"); reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Songs, '")).firstMatch).tap(); XCTAssertTrue(app.buttons["Downloaded"].waitForExistence(timeout: 5)); sleep(1) }
    /// Scrolls down until it can be tapped.
    func reach(_ e: XCUIElement) -> XCUIElement { for _ in 0..<6 where !(e.exists && e.isHittable && e.frame.maxY < 760) { app.swipeUp(velocity: .slow); sleep(1) }; return e }

    /// What the app asked the stand-in for.
    func asked() -> [String] { (try? Data(contentsOf: URL(string: "http://localhost:8799/log")!)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [] }
    func seconds(_ s: String) -> Int { s.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 } }
    /// The time written below the slider. The slider's own value lags in tests.
    var clock: XCUIElement { app.scrollViews["player"].staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+:[0-9]{2}")).firstMatch }

    /// The time goes on from there. A slow Mac needs a while to get the stream going again.
    func moves(from t: Int, _ why: String) { for _ in 0..<20 where seconds(clock.label) <= t { sleep(1) }; XCTAssertGreaterThan(seconds(clock.label), t, why) }

    /// Runs first, on an empty library: a copied playlist link brings all its songs, in order, as a playlist.
    func testAWholePlaylist() {
        launch(look: "1", songs: []); sleep(2)
        UIPasteboard.general.string = "https://youtube.com/playlist?list=PLroadsongs&si=abc"
        app.tabBars.buttons["Add"].firstMatch.tap(); sleep(2)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if board.buttons["Allow Paste"].waitForExistence(timeout: 5) { board.buttons["Allow Paste"].tap() }
        XCTAssertTrue(app.staticTexts["Road songs"].waitForExistence(timeout: 15)); shot("25-playlist-arriving")
        XCTAssertTrue(app.staticTexts["Saved, 7 songs"].waitForExistence(timeout: 60), "all pages arrive"); shot("26-playlist-saved")
        // A tap on it in Add leads to its page.
        app.staticTexts["Road songs"].firstMatch.tap(); XCTAssertTrue(app.buttons["Shuffle"].firstMatch.waitForExistence(timeout: 5), "opens from Add"); sleep(1); shot("27-road-songs")
        XCTAssertFalse(app.buttons["Done"].exists)

        // From the last song, the player goes on with similar ones, and any of them can be chosen.
        let last = app.staticTexts["Undertow"].firstMatch
        for _ in 0..<5 where !(last.exists && last.isHittable && last.frame.maxY < 640) { app.swipeUp(velocity: .slow); sleep(1) }
        last.tap(); XCTAssertTrue(app.buttons["mini"].firstMatch.waitForExistence(timeout: 10)); sleep(1); shot("27-back-stays")
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.isHittable && back.frame.minY > 40, "the way back is there however far the page is scrolled")
        app.buttons["mini"].firstMatch.tap(); sleep(2); shot("28-player-last-song")
        let page = app.scrollViews["player"]
        XCTAssertTrue(page.staticTexts["Similar songs"].waitForExistence(timeout: 10), "goes on with similar songs")
        page.swipeUp(); sleep(1); shot("29-up-next"); XCTAssertFalse(page.staticTexts["Earlier in this list"].exists); XCTAssertFalse(page.staticTexts["Road songs"].exists)
        let pick = page.staticTexts["Glass Garden"].firstMatch
        XCTAssertTrue(pick.exists); pick.tap(); sleep(2)
        page.swipeDown(); sleep(1); if page.exists { page.swipeDown() }; sleep(1); shot("30-chosen-song")   // the first one can already close the player
        if app.buttons["Close player"].exists, app.buttons["Close player"].isHittable { app.buttons["Close player"].tap(); sleep(1) }
        XCTAssertTrue(app.buttons["mini"].firstMatch.staticTexts["Glass Garden"].exists || app.buttons["mini"].firstMatch.label.contains("Glass Garden"), "the chosen song plays")
        back.tap(); sleep(1); XCTAssertTrue(app.staticTexts["Recently added"].exists, "back in the library")
    }

    func testListening() {
        launch(look: "1"); waitForSongs(); tab("Home")
        shot("01-home-light")

        // Tap: favorite, and nothing opens.
        app.swipeUp(); sleep(1)
        heart.tap()
        XCTAssertTrue(any("1 song").waitForExistence(timeout: 5), "it is in Favorites"); sleep(1)
        // Favorites now has its shelf. From here on, another favorite must not move anything.
        let h = heart, p = h.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), y0 = h.frame.midY, was = h.value as? String
        p.tap(); sleep(1)
        XCTAssertNotEqual(h.value as? String, was); XCTAssertEqual(h.frame.midY, y0, accuracy: 1, "rows stay where they are")
        XCTAssertFalse(app.staticTexts["Add to playlist"].exists)

        // Hold and let go in place: the list stays for ordinary taps.
        p.press(forDuration: 0.7)
        XCTAssertTrue(app.staticTexts["Add to playlist"].waitForExistence(timeout: 3))
        let row = app.otherElements["picker"].buttons["Melancholia"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 2)); sleep(1); shot("02-picker-light")
        let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: row.frame.midX, dy: row.frame.midY))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.1)).tap(); sleep(3)

        // The real thing: one touch, hold, slide, release.
        p.press(forDuration: 0.5, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(any("Melancholia").waitForExistence(timeout: 3), "one press adds to the playlist")
        XCTAssertFalse(app.staticTexts["Add to playlist"].exists); sleep(3)
        p.press(forDuration: 0.5, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.95)), withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertFalse(app.staticTexts["Add to playlist"].waitForExistence(timeout: 1), "letting go elsewhere changes nothing")

        // Remove a download: the song stays, with the cloud. Tapping it fetches it again and plays.
        let more = app.buttons["more Harbour Lights"].firstMatch
        openSongs(); _ = reach(more)
        let y = more.frame.midY; more.tap(); sleep(1); shot("03-menu-light")
        app.buttons["Remove download"].firstMatch.tap(); sleep(1)
        XCTAssertTrue(any("Not downloaded").waitForExistence(timeout: 3)); shot("04-not-downloaded-light")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: y)).tap()
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 45), "plays after downloading again")
        XCTAssertTrue(any("Not downloaded").waitForNonExistence(timeout: 30), "and comes back to the phone meanwhile")

        app.buttons["mini"].firstMatch.tap(); sleep(2); shot("05-player-light")
        let clock = app.sliders["Position"].value as? String; sleep(3)
        XCTAssertNotEqual(clock, app.sliders["Position"].value as? String, "time moves on")
        heart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.6); sleep(1)
        XCTAssertTrue(app.staticTexts["Add to playlist"].exists, "the list shows above the player")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.1)).tap(); sleep(1)
        app.buttons["Next"].tap(); sleep(2)
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["Close player"].tap(); sleep(1)

        // Everything survives a restart.
        app.terminate(); launch(look: "2")
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 10)); sleep(3); shot("06-home-dark")
        tab("Library"); shot("07-library-dark")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Melancholia' AND label CONTAINS '1 song'")).firstMatch.exists)
        app.swipeUp(); sleep(1); shot("08-songs-dark")
        app.buttons["mini"].firstMatch.tap(); sleep(2); shot("09-player-dark")
        app.buttons["Close player"].tap(); sleep(1)
        tab("Discover"); XCTAssertTrue(app.staticTexts["Popular right now"].waitForExistence(timeout: 20) || any("Because you like").exists); sleep(1); shot("10-discover-dark")
        XCTAssertTrue(app.staticTexts["Albums by Marlo & the Quiet"].exists); XCTAssertTrue(app.staticTexts["Artists you might like"].exists)
    }

    func testCoversAndProfile() {
        launch(look: "1"); waitForSongs(); shot("11-library-light")
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Night drive'")).firstMatch).tap(); sleep(2); shot("12-playlist-light")
        app.buttons["Edit cover"].firstMatch.tap(); sleep(2); shot("13-editor-light")
        app.buttons["New one"].tap(); sleep(1); shot("14-editor-new-light")
        app.buttons["Purple"].firstMatch.tap(); sleep(1)
        XCTAssertTrue(app.buttons["Purple"].isSelected); shot("31-editor-purple")
        app.buttons["Dream"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Dream"].isSelected)
        app.buttons["Beams"].firstMatch.swipeLeft(); sleep(1); app.buttons["Petals"].firstMatch.tap(); sleep(1)
        app.sliders["Darkness"].adjust(toNormalizedSliderPosition: 0.8); sleep(1)
        app.buttons["Fine-tune"].firstMatch.tap(); sleep(1); shot("32-editor-fine-tune")
        app.scrollViews.containing(.slider, identifier: "Darkness").firstMatch.swipeUp(); sleep(1)
        app.buttons["Icon moon"].tap(); sleep(1); shot("15-editor-edited-light")
        XCTAssertTrue(any("Cover, Petals").exists)
        app.buttons["Done"].tap(); sleep(2); shot("16-playlist-edited-light")
        app.buttons["Back"].tap(); sleep(1); app.swipeDown(); app.swipeDown(); sleep(1)

        // A new playlist has its own cover at once.
        app.buttons["New playlist"].firstMatch.tap()
        sleep(1); shot("33-new-playlist-sheet")
        let artist = app.buttons["Ines Okafor, 2 songs"].firstMatch
        XCTAssertTrue(artist.exists, "artists with several songs are suggested"); artist.tap(); sleep(2)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ines Okafor' AND label CONTAINS '2 songs'")).firstMatch.exists)
        app.buttons["New playlist"].firstMatch.tap(); sleep(1)
        let name = app.textFields["Name"].firstMatch; name.tap(); name.typeText("Evening"); app.buttons["Create"].tap(); sleep(2); shot("17-new-playlist-light")

        tab("Home"); app.buttons["Profile"].firstMatch.tap(); sleep(1); shot("18-profile-light")
        let save = reach(app.buttons["Save a backup file"].firstMatch); shot("34-profile-bottom")
        save.tap(); sleep(3); shot("35-backup-share")
        XCTAssertTrue(any("Keeps backup").waitForExistence(timeout: 30)); app.terminate(); launch(look: "1"); sleep(2); app.buttons["Profile"].firstMatch.tap(); sleep(1)
        reach(any("Connected apps")).tap(); sleep(1); shot("19-connected-light")
        app.buttons["Connect Apple Music"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Disconnect Apple Music"].exists)
        app.buttons["Disconnect Apple Music"].tap(); sleep(1)
        app.terminate(); launch(look: "2"); sleep(2)
        app.buttons["Profile"].firstMatch.tap(); sleep(1); shot("20-profile-dark")
        reach(any("Connected apps")).tap(); sleep(1); shot("21-connected-dark")
    }

    /// The question about taste, the weekly mix made from it, a song played without saving it, and what the player's menu opens.
    func testTasteAndMix() {
        launch(look: "2", songs: [], taste: true)
        XCTAssertTrue(app.staticTexts["What do you like?"].waitForExistence(timeout: 15)); sleep(1); shot("90-taste")
        app.buttons["Brazilian phonk"].tap(); app.buttons["Montagem"].tap()
        // Any genre can be added by name, unless there is no music for it.
        let genre = app.textFields["Find or add any genre"].firstMatch
        genre.tap(); genre.typeText("nonsense\n"); XCTAssertTrue(any("has nothing called nonsense").waitForExistence(timeout: 10)); shot("90-genre-unknown")
        app.buttons["Clear"].firstMatch.tap(); genre.tap(); genre.typeText("zouk"); sleep(1); shot("90-genre-typed")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add ' AND label CONTAINS 'zouk'")).firstMatch.tap(); sleep(3)
        XCTAssertTrue(app.buttons["zouk"].isSelected, "added and chosen"); app.swipeUp()
        let field = reach(app.textFields["Find an artist"].firstMatch); field.tap(); field.typeText("marlo\n")
        let add = app.buttons["Add Marlo & the Quiet"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10)); add.tap(); sleep(1); shot("91-taste-chosen")
        app.buttons["Done"].firstMatch.tap(); sleep(3)
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'New for you' AND label CONTAINS 'you have not heard'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20)); shot("92-home-empty"); reach(card).tap()
        let song = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New song'")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 40), "the mix is made"); sleep(2); shot("93-mix")
        let name = String(song.label.prefix(10)); song.tap()
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 30), "plays without being saved"); sleep(7)
        app.buttons["mini"].firstMatch.tap(); sleep(2); shot("94-player-dark")
        func more(_ item: String) { app.buttons["More for this song"].firstMatch.tap(); sleep(1); app.buttons[item].firstMatch.tap(); sleep(2) }
        app.buttons["More for this song"].firstMatch.tap(); sleep(1); shot("95-player-menu"); app.buttons["Lyrics"].firstMatch.tap(); sleep(4); shot("96-lyrics")
        app.buttons["Done"].firstMatch.tap(); sleep(1)
        more("Sound"); app.buttons["Phonk"].firstMatch.tap(); sleep(2); shot("97-sound"); app.buttons["Done"].firstMatch.tap(); sleep(1)
        let clock = app.sliders["Position"].value as? String; sleep(3)
        XCTAssertNotEqual(clock, app.sliders["Position"].value as? String, "goes on through the equalizer"); XCTAssertTrue(app.buttons["Pause"].firstMatch.exists)
        more("Sleep timer"); app.buttons["15 minutes"].firstMatch.tap(); sleep(3)
        // The menu says when. Songs are short here, so whichever plays now is the one saved.
        app.buttons["More for this song"].firstMatch.tap(); sleep(1); XCTAssertTrue(any("Sleep timer, ").exists, "the timer is set")
        app.buttons["Save to library"].firstMatch.tap(); sleep(2); app.buttons["Close player"].tap(); sleep(1)
        app.buttons["Back"].firstMatch.tap(); sleep(1); shot("98-home-played")
        XCTAssertTrue(app.staticTexts["Recently played"].exists); XCTAssertTrue(any(name).exists)
        openSongs(); XCTAssertTrue(app.scrollViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'New song'")).firstMatch.exists, "saved from the player"); shot("99-songs-dark")
        XCTAssertTrue(app.buttons["Back"].firstMatch.isHittable); app.buttons["Back"].firstMatch.tap(); sleep(1)
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Artists, '")).firstMatch).tap(); sleep(2); shot("89-artists")
        app.terminate(); launch(look: "2", songs: [], taste: true); sleep(4)
        XCTAssertFalse(app.staticTexts["What do you like?"].exists, "asked only once")
    }

    /// Search in Discover, an album saved as a whole, then deleted as a whole from the history.
    func testAlbumAndHistory() {
        launch(look: "1", songs: [1]); sleep(4); tab("Discover")
        XCTAssertTrue(app.staticTexts["Popular right now"].waitForExistence(timeout: 20))
        let field = app.textFields["Artist, album or song"].firstMatch
        field.tap(); field.typeText("marlo\n")
        XCTAssertTrue(app.staticTexts["Artists"].waitForExistence(timeout: 10)); sleep(1); shot("50-discover-search")
        XCTAssertTrue(app.staticTexts["Songs"].exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Marlo & the Quiet'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Top songs"].waitForExistence(timeout: 10)); sleep(1); shot("51-artist")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Night Market'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Download album"].waitForExistence(timeout: 10)); sleep(1); shot("52-album")
        app.buttons["Download album"].tap()
        XCTAssertTrue(any("In your library").waitForExistence(timeout: 90)); sleep(2)
        // A song of an album is followed by that album, picked in Discover or in the library.
        func follows(_ shotName: String) {
            XCTAssertTrue(app.buttons["mini"].firstMatch.waitForExistence(timeout: 10)); sleep(1); app.buttons["mini"].firstMatch.tap(); sleep(2)
            let page = app.scrollViews["player"]
            XCTAssertTrue(page.staticTexts["Tin Roof"].exists); shot(shotName)
            page.swipeUp(); sleep(1); XCTAssertFalse(page.staticTexts["Paper Lanterns"].exists, "only what really comes next"); XCTAssertFalse(page.staticTexts["Harbour Lights"].exists)
            page.swipeDown(); sleep(1); if !page.exists { app.buttons["mini"].firstMatch.tap(); sleep(2) }   // a short page closes on the first pull
        }
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saturn Is Leaving'")).firstMatch.tap(); follows("62-album-up-next")

        // Down to Up next, back up, and at once a pull closes the player. No waiting in between.
        let page = app.scrollViews["player"]
        page.swipeUp(velocity: .fast); page.swipeDown(velocity: .fast)
        if app.buttons["Close player"].exists { page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 0.02, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)), withVelocity: .fast, thenHoldForDuration: 0) }
        XCTAssertTrue(app.buttons["Close player"].waitForNonExistence(timeout: 2), "pulled away")

        tab("Library"); shot("53-library-albums")
        XCTAssertTrue(app.staticTexts["Albums"].isHittable)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Night Market' AND label CONTAINS '3 songs'")).firstMatch.exists)
        tab("Home"); app.swipeDown(); app.scrollViews.staticTexts["Saturn Is Leaving"].firstMatch.tap(); sleep(1); follows("63-home-up-next")
        if app.buttons["Close player"].exists { app.buttons["Close player"].tap(); sleep(1) }; tab("Library")

        app.tabBars.buttons["Add"].firstMatch.tap(); sleep(2); shot("54-history")
        app.buttons["Delete Night Market"].firstMatch.tap(); sleep(1); shot("55-delete-all")
        app.buttons["Delete 3 songs"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete Night Market"].waitForNonExistence(timeout: 10)); sleep(1)
        app.buttons["Done"].tap(); sleep(1)
        XCTAssertTrue(any("1 song").waitForExistence(timeout: 5), "only the other song is left")
        XCTAssertFalse(app.staticTexts["Albums"].exists)
    }

    /// Favorites on Home, a swipe that deletes, Undo, and the look changing inside Profile.
    func testFavoritesAndSwipe() {
        launch(look: "1", songs: [1, 2, 4]); waitForSongs("3 songs"); tab("Home")
        heart.tap(); sleep(3); app.swipeDown(); shot("56-home-favorites")
        XCTAssertTrue(app.buttons["Play Favorites"].exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Favorites'")).firstMatch.tap(); sleep(1)
        XCTAssertTrue(app.buttons["Shuffle"].waitForExistence(timeout: 5)); app.buttons["Back"].tap(); sleep(1); openSongs(); shot("57-songs")
        let row = app.staticTexts["Harbour Lights"].firstMatch
        func swipe(_ far: CGFloat) { let a = row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)); a.press(forDuration: 0.02, thenDragTo: a.withOffset(CGVector(dx: -far, dy: 0)), withVelocity: .default, thenHoldForDuration: 0.1) }
        swipe(50); sleep(1); XCTAssertTrue(row.exists, "a short swipe changes nothing")
        XCTAssertFalse(app.buttons["mini"].exists, "and does not start the song")
        swipe(160); XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 3)); shot("58-deleted")
        XCTAssertFalse(row.exists); app.buttons["Undo"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3), "back again")
        tab("Home"); app.swipeDown(); app.buttons["Profile"].firstMatch.tap(); sleep(1); app.buttons["Dark"].firstMatch.tap(); sleep(1); shot("59-profile-turned-dark")
    }

    /// A 44-minute song starts at once, without being fetched or saved, and its video plays in the size that is chosen.
    func testInstant() {
        launch(look: "1", songs: [1]); sleep(4); tab("Discover")
        let field = app.textFields["Artist, album or song"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("long mix\n")
        let song = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Long Mix'")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 10)); song.tap()
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 10), "starts at once")
        app.buttons["mini"].firstMatch.tap(); sleep(3); shot("66-instant")
        let a = seconds(clock.label); sleep(4); XCTAssertGreaterThan(seconds(clock.label), a, "it is heard")
        app.sliders["Position"].firstMatch.adjust(toNormalizedSliderPosition: 0.5); sleep(4)
        let b = seconds(clock.label); XCTAssertGreaterThan(b, 900, "anywhere in it"); moves(from: b, "plays on from there")
        XCTAssertTrue(asked().contains { $0.contains("/hls/longsong001/a.ts") }); XCTAssertFalse(asked().contains { $0.contains("videoplayback?id=longsong001") }, "nothing is downloaded")
        // The video, in one size and then another, at the same moment.
        app.segmentedControls.buttons["Video"].tap()
        XCTAssertTrue(app.buttons["Full screen"].firstMatch.waitForExistence(timeout: 20)); sleep(3); shot("67-instant-video")
        for size in ["360p", "1080p"] {
            app.buttons["Video quality"].firstMatch.tap(); sleep(1); shot("68-quality-\(size)"); app.buttons[size].firstMatch.tap(); sleep(5)
            XCTAssertTrue(app.buttons["Full screen"].firstMatch.waitForExistence(timeout: 20)); XCTAssertEqual(app.buttons["Video quality"].firstMatch.value as? String, size)
            let c = seconds(clock.label); moves(from: c, "\(size) plays"); XCTAssertGreaterThan(c, 900, "from the same moment")
        }
        shot("69-video-1080")
        let sizes = asked().filter { $0.contains("/hls/longsong001/") && $0.contains("m3u8") }
        XCTAssertTrue(sizes.last { !$0.contains("sound") && !$0.contains("master") }?.contains("1080") == true, "asks for that size: \(sizes.suffix(6))")
        app.buttons["Close player"].tap(); sleep(1); tab("Library"); XCTAssertTrue(any("Songs, 1 song").exists, "not in the library")
    }

    /// A song whose stream dies plays on by itself, and so does the next one.
    func testBrokenStream() {
        launch(look: "1", songs: [1]); sleep(4); tab("Discover")
        let field = app.textFields["Artist, album or song"].firstMatch
        func find(_ words: String, _ name: String) {
            XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); if app.buttons["Clear"].firstMatch.exists { app.buttons["Clear"].firstMatch.tap(); field.tap() }
            field.typeText(words + "\n"); let song = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(song.waitForExistence(timeout: 10)); song.tap()
        }
        find("cut short", "Cut Short"); XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 45))
        sleep(45); shot("120-cut-short")   // the player gives the stream up, and the song is fetched whole instead
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 45), "plays on by itself")
        XCTAssertEqual(app.state, .runningForeground, "does not crash")
        find("long mix", "Long Mix"); XCTAssertTrue(app.buttons["mini"].firstMatch.waitForExistence(timeout: 10)); sleep(8)
        app.buttons["mini"].firstMatch.tap(); sleep(2); let a = seconds(clock.label); sleep(4); XCTAssertGreaterThan(seconds(clock.label), a, "the next song plays"); shot("121-after-cut")
    }

    /// Songs chosen by hand keep their place in Up next when another song of the list is tapped, and none comes twice.
    func testPlayNextAndLast() {
        launch(look: "1", songs: [1, 2, 4, 5]); waitForSongs("4 songs"); openSongs()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'more '")).allElementsBoundByIndex.map { String($0.identifier.dropFirst(5)) }
        XCTAssertEqual(rows.count, 4)
        func put(_ n: Int, _ how: String) { app.buttons["more " + rows[n]].firstMatch.tap(); sleep(1); app.buttons[how].firstMatch.tap(); sleep(2) }
        app.staticTexts[rows[0]].firstMatch.tap(); XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 20))
        put(3, "Play next"); put(2, "Play last")
        app.staticTexts[rows[1]].firstMatch.tap(); sleep(3)   // 0 1 2 3 becomes 0 1 (3) (2)
        app.buttons["mini"].firstMatch.tap(); sleep(2)
        let page = app.scrollViews["player"]; page.swipeUp(); sleep(1); shot("125-by-hand")
        let a = page.staticTexts.matching(NSPredicate(format: "label == %@", rows[3])), b = page.staticTexts.matching(NSPredicate(format: "label == %@", rows[2]))
        XCTAssertEqual(a.count, 1, "once"); XCTAssertEqual(b.count, 1, "once")
        XCTAssertLessThan(a.firstMatch.frame.minY, b.firstMatch.frame.minY, "next comes before last")
    }

    /// The pink look on every main page, kept after a restart, and the sound toys.
    func testPinkAndToys() {
        launch(look: "1"); waitForSongs(); tab("Home"); app.buttons["Profile"].firstMatch.tap(); sleep(1)
        app.buttons["Pink"].firstMatch.tap(); sleep(1); shot("100-pink-profile")
        app.buttons["Done"].firstMatch.tap(); sleep(1); shot("101-pink-home"); tab("Library"); shot("102-pink-library")
        app.scrollViews.staticTexts["Small Hours"].firstMatch.tap(); XCTAssertTrue(app.buttons["mini"].firstMatch.waitForExistence(timeout: 10))
        tab("Discover"); sleep(4); shot("103-pink-discover"); app.buttons["mini"].firstMatch.tap(); sleep(2); shot("104-pink-player"); app.buttons["Close player"].tap(); sleep(1)
        app.terminate(); launch(look: "3"); XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 10), "opens again in pink"); sleep(2)

        app.buttons["Profile"].firstMatch.tap(); sleep(1); reach(app.buttons["Sound toys"].firstMatch).tap(); sleep(2); shot("110-toys")
        func open(_ name: String) { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap(); sleep(2) }
        /// What lies on top. The pages under a sheet have buttons of the same name.
        func top(_ words: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).allElementsBoundByIndex.last { $0.isHittable } ?? app.buttons[words].firstMatch }
        let play = app.buttons["toy play"].firstMatch
        func back() { for n in ["Water out", "Remix", "Mash two songs", "Finger pad"] where app.navigationBars[n].exists { app.navigationBars[n].buttons.firstMatch.tap() }; sleep(1) }
        open("Water out"); shot("111-water"); app.buttons["Start"].tap(); sleep(3); shot("112-water-on")
        XCTAssertTrue(app.buttons["Stop"].exists, "it sounds"); app.buttons["Stop"].tap(); XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 3)); back()
        open("Remix"); app.buttons["Slowed"].tap(); play.tap(); sleep(3); shot("113-remix"); XCTAssertEqual(play.label, "Stop")
        app.buttons["8D"].tap(); sleep(1); app.buttons["Underwater"].tap(); sleep(2); play.tap(); sleep(1); XCTAssertEqual(play.label, "Play"); back()
        open("Mash two songs"); app.buttons["deck 1"].firstMatch.tap(); sleep(2); shot("114-pick-song")
        top("Undertow").tap(); sleep(2)
        play.tap(); sleep(3); shot("115-mash"); XCTAssertEqual(play.label, "Stop")
        app.sliders["Mix"].adjust(toNormalizedSliderPosition: 0.8); app.buttons["Ahead 5 seconds"].firstMatch.tap(); sleep(1); play.tap(); back()
        open("Finger pad"); let pad = any("Finger pad, "); _ = pad
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.3, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.35)), withVelocity: .slow, thenHoldForDuration: 0.5); shot("116-pad"); back()
        top("Done").tap(); sleep(1); top("Done").tap(); sleep(1)
        top("Play").tap(); XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 10), "music goes on afterwards")
    }

    /// A video plays with its sound, and can be saved; then it stays in the Library.
    func testVideo() {
        launch(look: "1", songs: [1]); waitForSongs("1 song"); openSongs()
        reach(app.buttons["more Harbour Lights"].firstMatch).tap(); sleep(1); app.buttons["Watch video"].firstMatch.tap()
        // It plays in the player itself, in place of the cover, and the song is one tap away.
        let film = app.buttons["Full screen"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 60)); sleep(3); shot("60-video")
        app.segmentedControls.buttons["Song"].tap(); sleep(2); XCTAssertFalse(film.exists); XCTAssertTrue(app.buttons["Pause"].firstMatch.exists, "the song plays on")
        app.segmentedControls.buttons["Video"].tap(); XCTAssertTrue(film.waitForExistence(timeout: 10))
        // The sound has to go on with Keeps in the background.
        app.buttons["Repeat"].tap(); app.buttons["Repeat"].tap()   // this one song, whatever its length
        let place = app.sliders["Position"].firstMatch
        place.adjust(toNormalizedSliderPosition: 0.05); sleep(1)
        let before = clock.label
        // Near the start, where the slider was put, and not still at the place it had reached.
        XCTAssertTrue((1...12).contains(clock.label.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }), "the slider moves the song: \(before)")
        XCUIDevice.shared.press(.home); sleep(8); app.activate()
        XCTAssertTrue(clock.waitForExistence(timeout: 10)); let after = clock.label
        XCTAssertGreaterThanOrEqual(seconds(after) - seconds(before), 6, "went on in the background, \(before) to \(after)"); sleep(2)
        film.tap(); sleep(3); shot("64-video-full")
        let close = app.buttons["Close full screen"].firstMatch
        sleep(4); XCTAssertFalse(close.exists, "the buttons go away"); app.buttons["full video"].firstMatch.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5)); close.tap(); sleep(3)
        for _ in 0..<4 where !film.exists { if !close.exists { app.buttons["full video"].firstMatch.tap() }; if close.exists { close.tap() }; sleep(3) }   // the buttons can hide before a slow Mac taps
        shot("65-video-back")
        XCTAssertTrue(film.exists)
        app.buttons["Video quality"].firstMatch.tap(); sleep(1); app.buttons["Save video on this iPhone"].firstMatch.tap()
        XCTAssertTrue(any("Saved the video").waitForExistence(timeout: 40)); XCTAssertTrue(film.exists, "what plays plays on")
        app.buttons["Close player"].tap(); sleep(1); tab("Library"); shot("61-videos")
        let saved = reach(app.buttons["Video, Harbour Lights"].firstMatch); XCTAssertTrue(saved.isHittable); saved.tap(); XCTAssertTrue(film.waitForExistence(timeout: 10), "plays from the phone")
    }

    /// The next song has to start while Keeps is in the background.
    func testBackgroundCarriesOn() {
        launch(look: "1"); waitForSongs(); openSongs()
        let song = app.scrollViews.staticTexts["Small Hours"].firstMatch   // not the small player, which can show the same name
        for _ in 0..<8 where !(song.exists && song.isHittable && song.frame.maxY < 640) { app.swipeUp(velocity: .slow); sleep(1) }
        // Tap only once the list has stopped moving, or the tap lands on the row below.
        var y = song.frame.minY; sleep(1)
        for _ in 0..<5 where song.frame.minY != y { y = song.frame.minY; sleep(1) }
        shot("39-before-tap"); song.tap()
        XCTAssertTrue(app.buttons["mini"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["mini"].firstMatch.tap(); sleep(3)
        XCTAssertTrue(app.scrollViews["player"].staticTexts["Small Hours"].exists)
        app.buttons["Repeat"].tap()   // the song can be the last one
        app.sliders["Position"].adjust(toNormalizedSliderPosition: 0.8); sleep(1)
        XCUIDevice.shared.press(.home); sleep(25)
        app.activate(); sleep(2); shot("22-after-background")
        XCTAssertFalse(app.scrollViews["player"].staticTexts["Small Hours"].exists, "moved on by itself")
        XCTAssertTrue(app.buttons["Pause"].firstMatch.exists, "still playing")
        app.buttons["Close player"].tap()
    }

    /// The library must keep answering while it is scrolled up and down.
    func testBScrolling() {
        launch(look: "1"); waitForSongs()
        for n in 0..<8 {
            if n == 4 { openSongs() }
            let t = Date()
            for _ in 0..<3 { app.swipeUp() }
            for _ in 0..<3 { app.swipeDown() }
            _ = app.scrollViews.staticTexts["Small Hours"].firstMatch.exists
            print("SCROLL round \(n): \(Int(Date().timeIntervalSince(t))) s"); XCTAssertLessThan(Date().timeIntervalSince(t), 40, "keeps answering")
        }
    }

    /// A Spotify playlist becomes a playlist of the same songs, and says which one YouTube does not have.
    func testSpotify() {
        launch(look: "1", songs: []); sleep(2)
        UIPasteboard.general.string = "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc"
        app.tabBars.buttons["Add"].firstMatch.tap(); sleep(2)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if board.buttons["Allow Paste"].waitForExistence(timeout: 5) { board.buttons["Allow Paste"].tap() }
        XCTAssertTrue(app.staticTexts["Spotify mix"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Not on YouTube: Nobody Atall - Nowhere To Be Found"].waitForExistence(timeout: 60)); shot("40-spotify-saved")
        app.buttons["Done"].tap(); sleep(1); tab("Library")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Spotify mix'")).firstMatch.tap(); sleep(2); shot("41-spotify-playlist")
        for s in ["Saturn Is Leaving", "Harbour Lights", "Small Hours"] { XCTAssertTrue(app.staticTexts[s].exists, s) }
    }

    /// Spotify's data file brings playlists, liked songs and albums, and the year of listening.
    func testMove() {
        launch(look: "1", songs: [1]); sleep(4)
        app.buttons["Profile"].firstMatch.tap(); sleep(1)
        app.buttons["Move from Spotify"].firstMatch.tap(); sleep(1); shot("70-move-steps")
        let choose = app.buttons["Choose the file"].firstMatch
        for _ in 0..<3 where !(choose.exists && choose.isHittable) { app.swipeUp(); sleep(1) }
        choose.tap()
        let go = app.buttons["Move 5 songs"].firstMatch
        XCTAssertTrue(app.switches.matching(NSPredicate(format: "label CONTAINS 'Late drive 2'")).firstMatch.waitForExistence(timeout: 20)); shot("71-move-found")
        for _ in 0..<3 where !(go.exists && go.isHittable) { app.swipeUp(); sleep(1) }
        go.tap(); sleep(4); shot("72-moving")
        app.navigationBars.buttons.firstMatch.tap(); sleep(1); app.buttons["Your year"].firstMatch.tap(); sleep(4)
        for n in 0..<7 { shot("7\(n + 3)-year"); if n < 6 { app.swipeLeft(); sleep(2) } }
        if !app.buttons["Share"].waitForExistence(timeout: 5) { app.swipeLeft(); sleep(2) }   // a slow Mac can lose one swipe
        XCTAssertTrue(any("Harbour Lights").exists); XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 10))
        app.buttons["Close your year"].tap(); sleep(1); app.buttons["Done"].firstMatch.tap(); sleep(1)
        tab("Library")
        XCTAssertTrue(app.staticTexts["Albums"].waitForExistence(timeout: 60)); sleep(3); shot("80-library-moved")
        for name in ["Night Market", "Late drive, 2 songs", "Late drive 2, 1 song"] { XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.exists, name) }
        tab("Home"); app.swipeDown(); shot("81-home-year")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Favorites' AND label MATCHES '.*([2-9]|10) songs.*'")).firstMatch.exists, "liked songs")
    }

    /// A SoundCloud song link brings the same song; a SoundCloud playlist says that it can't.
    func testSoundCloud() {
        launch(look: "1", songs: []); sleep(2)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        UIPasteboard.general.string = "https://soundcloud.com/marlo/tin-roof?si=abc&utm_source=clipboard"
        app.tabBars.buttons["Add"].firstMatch.tap(); sleep(2)
        if board.buttons["Allow Paste"].waitForExistence(timeout: 5) { board.buttons["Allow Paste"].tap() }
        XCTAssertTrue(app.staticTexts["Tin Roof"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 30)); shot("48-soundcloud-saved")
        app.buttons["Done"].tap(); sleep(1)
        UIPasteboard.general.string = "https://soundcloud.com/marlo/sets/night-market"
        app.tabBars.buttons["Add"].firstMatch.tap(); sleep(2)
        if board.buttons["Allow Paste"].waitForExistence(timeout: 5) { board.buttons["Allow Paste"].tap() }
        XCTAssertTrue(any("only save single songs").waitForExistence(timeout: 15)); shot("49-soundcloud-playlist")
        app.buttons["Cancel"].firstMatch.tap()
    }

    /// Signing in brings the account's Music and Podcasts into Discover; a song from there can be saved; disconnecting removes them.
    func testYouTubeAccount() {
        launch(look: "1"); waitForSongs(); tab("Discover"); sleep(1); shot("42-discover-connect")
        app.buttons["Connect YouTube"].tap()
        let go = app.webViews.buttons["Continue"].firstMatch
        XCTAssertTrue(go.waitForExistence(timeout: 20)); sleep(1); shot("43-sign-in"); go.tap()
        XCTAssertTrue(app.staticTexts["Music from your YouTube"].waitForExistence(timeout: 40)); sleep(1); shot("44-discover-mine")
        XCTAssertTrue(app.staticTexts["Podcasts from your YouTube"].exists)
        XCTAssertTrue(app.staticTexts["Talking about records"].exists)
        XCTAssertFalse(app.staticTexts["A live stream"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Harbour Lights' AND label CONTAINS 'Ines Okafor, '")).count, 2, "in both parts")
        app.terminate(); launch(look: "1"); sleep(2); tab("Discover")
        XCTAssertTrue(app.staticTexts["Music from your YouTube"].waitForExistence(timeout: 20), "stays connected")
        let save = app.buttons["Save Glass Garden"].firstMatch
        XCTAssertTrue(save.exists, "not saved before"); save.tap()
        XCTAssertTrue(any("Glass Garden, in your library").waitForExistence(timeout: 20), "saved from Discover")
        openSongs()
        let here = app.scrollViews.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Glass Garden' AND NOT label CONTAINS 'ownload'")).firstMatch
        XCTAssertTrue(here.waitForExistence(timeout: 25), "and downloaded"); shot("47-from-discover")
        tab("Home"); app.buttons["Profile"].firstMatch.tap(); sleep(1); reach(any("Connected apps")).tap(); sleep(1); shot("45-connected-account")
        app.buttons["Disconnect YouTube"].tap()
        XCTAssertTrue(app.buttons["Connect YouTube"].waitForExistence(timeout: 10))
    }

    /// The real Google page has to open inside the app. Only looked at, because it needs the internet.
    func testRealSignInPage() {
        app = XCUIApplication(); app.launch(); sleep(2)
        app.tabBars.buttons["Discover"].firstMatch.tap(); sleep(2)
        app.buttons["Connect YouTube"].tap()
        let there = app.webViews.textFields.firstMatch.waitForExistence(timeout: 60); sleep(2); shot("46-google-sign-in")
        XCTAssertTrue(there, "Google's sign-in page is there")
    }

    /// The real YouTube Music: search, an artist, an album. Skipped when it does not answer the test computer.
    func testRealSearch() throws {
        app = XCUIApplication(); app.launch(); sleep(2); tab("Discover")
        let field = app.textFields["Artist, album or song"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("hozier\n")
        let there = app.staticTexts["Artists"].waitForExistence(timeout: 30); sleep(3); shot("70-real-search")
        try XCTSkipUnless(there || app.staticTexts["Songs"].exists, "YouTube did not answer")
        XCTAssertTrue(app.staticTexts["Albums"].exists)
        app.buttons.matching(NSPredicate(format: "label ==[c] 'Hozier'")).firstMatch.tap(); sleep(6); shot("71-real-artist")
        XCTAssertTrue(app.staticTexts["Albums"].exists)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Hozier' AND label MATCHES '.*[0-9]{4}'")).firstMatch
        album.tap(); XCTAssertTrue(app.buttons["Download album"].waitForExistence(timeout: 10)); sleep(5); shot("72-real-album")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES '.*[0-9]+ songs?'")).firstMatch.exists)
    }

    /// A copied link starts saving as soon as Add opens, and finishes.
    func testCopiedLink() {
        launch(look: "2"); waitForSongs()
        UIPasteboard.general.string = "https://youtu.be/keepsong003?si=abc"
        app.tabBars.buttons["Add"].firstMatch.tap(); sleep(2)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if board.buttons["Allow Paste"].waitForExistence(timeout: 5) { board.buttons["Allow Paste"].tap() }
        XCTAssertTrue(app.descendants(matching: .any)["adding"].firstMatch.waitForExistence(timeout: 10), "starts without another tap")
        XCTAssertTrue(app.staticTexts["Leaving Again"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 15), "the song reaches the phone"); shot("23-add-dark")
        let field = app.textFields.firstMatch
        field.tap(); field.typeText("open window\n")
        XCTAssertTrue(app.staticTexts["Results"].waitForExistence(timeout: 10)); sleep(1); shot("24-search-dark")
        app.buttons["Done"].firstMatch.tap(); sleep(1); app.tabBars.buttons["Add"].firstMatch.tap(); sleep(2)
        if board.buttons["Allow Paste"].waitForExistence(timeout: 3) { board.buttons["Allow Paste"].tap() }
        app.buttons["Play Leaving Again"].firstMatch.tap(); sleep(2); shot("24-played-from-add")
        XCTAssertTrue(app.scrollViews["player"].staticTexts["Leaving Again"].waitForExistence(timeout: 5), "a song just added plays from Add")
    }

    /// Runs last: iOS shows its own message after the change, and only a restart reliably gets past it in a test.
    func testZIcon() {
        func page() { app.buttons["Profile"].firstMatch.tap(); sleep(1); reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'App icon'")).firstMatch).tap(); sleep(2) }
        launch(look: "1"); sleep(2); page(); shot("36-icon-page")
        app.buttons["Purple"].firstMatch.tap(); app.buttons["Aurora"].firstMatch.tap(); sleep(2); shot("37-icon-built")
        app.buttons["Use this icon"].tap(); sleep(3); shot("38-icon-changed")
        app.terminate(); sleep(1); launch(look: "1"); sleep(2)
        let ok = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["OK"].firstMatch
        if ok.waitForExistence(timeout: 5) { ok.tap(); sleep(1) }
        page()
        XCTAssertTrue(app.buttons["In use"].exists, "the icon stays changed")
    }
}
