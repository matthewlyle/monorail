// Made from words.txt by tools/words.py. Change the words there.

nonisolated enum Say {
    // The app
    static let app = "Monorail"
    static let plex = "Plex"
    static let home = "Home"
    static let albumsTab = "Albums"
    static let artistsTab = "Artists"
    static let playlistsTab = "Playlists"
    static let collectionsTab = "Collections"
    static let search = "Search"
    static let settings = "Settings"
    static let library = "Library"

    // Counting
    static func songs(_ n: Int) -> String { n == 1 ? "\(n.formatted()) song" : "\(n.formatted()) songs" }
    static func albums(_ n: Int) -> String { n == 1 ? "\(n.formatted()) album" : "\(n.formatted()) albums" }
    static func songsUntil(_ n: Int, _ time: some CustomStringConvertible) -> String { n == 1 ? "\(n.formatted()) song, until \(time)" : "\(n.formatted()) songs, until \(time)" }
    static func of(_ n: some CustomStringConvertible, _ all: some CustomStringConvertible) -> String { "\(n) of \(all)" }
    static func ofSongs(_ n: some CustomStringConvertible, _ all: some CustomStringConvertible) -> String { "\(n) of \(all) songs" }
    static func percent(_ n: some CustomStringConvertible) -> String { "\(n) percent" }

    // Buttons
    static let play = "Play"
    static let pause = "Pause"
    static let playOrPause = "Play or pause"
    static let playNext = "Play Next"
    static let addToQueue = "Add to Queue"
    static func addSongToQueue(_ title: some CustomStringConvertible) -> String { "Add \(title) to Queue" }
    static let startRadio = "Start Radio"
    static let like = "Like"
    static let unlike = "Unlike"
    static func likeSong(_ title: some CustomStringConvertible) -> String { "Like \(title)" }
    static func unlikeSong(_ title: some CustomStringConvertible) -> String { "Unlike \(title)" }
    static let next = "Next"
    static let previous = "Previous"
    static let nextAlbum = "Next album"
    static let previousAlbum = "Previous album"
    static let open = "Open"
    static let back = "Back"
    static func backTo(_ title: some CustomStringConvertible) -> String { "Back to \(title)" }
    static let close = "Close"
    static let cancel = "Cancel"
    static let done = "Done"
    static let undo = "Undo"
    static let more = "More"
    static func moreFor(_ title: some CustomStringConvertible) -> String { "More for \(title)" }
    static let menu = "Menu"
    static let clear = "Clear"
    static let remove = "Remove"
    static func removeThing(_ title: some CustomStringConvertible) -> String { "Remove \(title)" }
    static func removeSongs(_ n: some CustomStringConvertible) -> String { "Remove \(n) Songs" }
    static let moveUp = "Move Up"
    static let moveDown = "Move Down"
    static let tryAgain = "Try again"
    static let tryAgainMenu = "Try Again"
    static let stop = "Stop"
    static let stoppedPlaying = "Stopped playing"

    // Welcome
    static let signIn = "Sign in with Plex"
    static let finishInBrowser = "Finish in your browser, then come back."
    static let finishOnPlex = "Finish on Plex's page."
    static let openPlexAgain = "Open Plex again"
    static let findingLibraries = "Finding your libraries"
    static let chooseLibrary = "Choose a library"
    static let chooseLater = "You can change it later in Settings."
    static let chooseAnother = "Choose another"
    static func signedInAs(_ name: some CustomStringConvertible) -> String { "Signed in as \(name)" }
    static let signedIn = "Signed in"
    static let signOut = "Sign out"
    static let gettingYourAlbums = "Getting your albums"
    static func getting(_ what: some CustomStringConvertible) -> String { "Getting \(what)" }
    static func gettingOf(_ n: some CustomStringConvertible, _ what: some CustomStringConvertible) -> String { "Getting \(n) of \(what)" }
    static func gettingNow(_ what: some CustomStringConvertible) -> String { "getting \(what)" }
    static let readingLibrary = "Reading your library"
    static let noLibraries = "No music libraries"
    static let noLibrariesWhy = "Your Plex account can't open any. Add music to your server, or ask someone to share theirs with you."
    static let checkAgain = "Check again"

    // When something can't be reached
    static func cantReach(_ name: some CustomStringConvertible) -> String { "Can't reach \(name)" }
    static let cantReachPlex = "Can't reach Plex"
    static let cantReachPlexNow = "Can't reach Plex."
    static let couldntReachPlex = "Couldn't reach Plex."
    static let cantReachServer = "Can't reach your Plex server"
    static let cantReachServerNow = "Can't reach your Plex server."
    static let couldntGetLibrary = "Couldn't get that library."
    static let checkInternet = "Check your internet connection."
    static let checkServer = "Make sure it's turned on and connected to the internet."
    static let checkSharedServer = "Ask whoever shares it to check that it's on."

    // Home and lists
    static let pickUpAgain = "Pick up again"
    static let newlyAdded = "Newly added"
    static let downloaded = "Downloaded"
    static let liked = "Liked"
    static let likedSongs = "Liked Songs"
    static let songsTitle = "Songs"
    static let popular = "Popular"
    static let similarArtists = "Similar artists you have"
    static let nothingMatches = "Nothing matches."
    static let nothingInLibraryMatches = "Nothing in your library matches."
    static let nothingDownloadedMatches = "Nothing you've downloaded matches."
    static let showAllOfIt = "Show all of it"
    static let showAllOfThem = "Show all of them"
    static let showLess = "Show less"
    static let showsAllOfIt = "Shows all of it"
    static let showsAllOfThem = "Shows all of them"
    static let showsLess = "Shows less"
    static let playsIt = "Plays it"
    static let playsRadio = "Plays them and artists who sound alike"
    static let openAlbum = "Open the album"
    static let opensAlbum = "Opens the album"
    static let openArtist = "Open the artist"
    static let offlineAlbums = "Albums you download show here when you're offline."
    static let offlineArtists = "Artists with a downloaded album show here when you're offline."
    static let offlinePlaylists = "Playlists you download show here when you're offline."
    static let offlineCollections = "Collections with a downloaded album show here when you're offline."

    // Search
    static let album = "Album"
    static let song = "Song"
    static let playlist = "Playlist"
    static let collection = "Collection"
    static let returnOpens = "Return opens."
    static let returnPlays = "Return plays. Shift-Return adds to the queue."
    static let returnDoesAll = "Return opens. Command-Return plays. Shift-Return adds to the queue."

    // Sorting and filters
    static let sort = "Sort"
    static let changesOrder = "Changes the order"
    static let artist = "Artist"
    static let title = "Title"
    static let name = "Name"
    static let year = "Year"
    static let lastPlayed = "Last played"
    static let filter = "Filter"
    static let filters = "Filters"
    static let clearFilters = "Clear filters"
    static let genre = "Genre"
    static let decade = "Decade"
    static let onlyShow = "Only show"
    static let notPlayed = "Not played"
    static let lossless = "Lossless"
    static let pickAsMany = "Pick as many as you like."
    static let noYear = "No year"
    static let noDate = "No date"
    static let today = "Today"
    static let yesterday = "Yesterday"

    // What's playing
    static let nowPlaying = "Now playing"
    static let openPlaying = "Open what's playing"
    static func playingSong(_ title: some CustomStringConvertible, _ artist: some CustomStringConvertible) -> String { "Playing: \(title), \(artist)" }
    static let time = "Time"
    static func pausedAt(_ time: some CustomStringConvertible) -> String { "Paused at \(time)" }
    static func pausedAtIn(_ time: some CustomStringConvertible, _ title: some CustomStringConvertible) -> String { "Paused at \(time) in \(title)" }
    static func pausedIn(_ title: some CustomStringConvertible) -> String { "Paused in \(title)" }
    static let notDownloaded = "Not downloaded"
    static let showTabs = "Show the tabs"

    // Queue
    static let queue = "Queue"
    static let queueEmpty = "Queue, empty"
    static func queueNext(_ title: some CustomStringConvertible) -> String { "Queue, next is \(title)" }
    static let closeQueue = "Close the queue"
    static let upNext = "Up next"
    static let now = "Now"
    static let played = "Played"
    static let spokenPlayed = "played"
    static let spokenPlaying = "playing"
    static let on = "on"
    static let off = "off"
    static let similar = "Similar"
    static let fromRadio = "From the radio"
    static let nothingQueued = "Nothing queued"
    static let queueHint = "Hold an album or a song and choose Add to Queue."
    static let queueHintMac = "Right-click an album or a song and choose Add to Queue."
    static let keepsGoing = "Keeps going"
    static let lastSong = "This is the last song"
    static let findSimilar = "Find something else similar"
    static let pickOthers = "Pick other songs"
    static let saveAsPlaylist = "Save as Playlist"
    static let addedToQueue = "Added to queue"
    static let playingNext = "Playing next"

    // Radio
    static let radio = "Radio"
    static func radioOf(_ name: some CustomStringConvertible) -> String { "\(name) radio" }
    static let getNewSongs = "Get New Songs"
    static let downloadRadio = "Download Radio"
    static let downloadRadioButton = "Download radio"
    static func downloadRadioOf(_ name: some CustomStringConvertible) -> String { "Download \(name) radio" }
    static let removeRadio = "Remove Downloaded Radio"
    static let stopRadio = "Stop Downloading Radio"
    static func radioOnWiFi(_ name: some CustomStringConvertible) -> String { "\(name) radio will download on Wi-Fi" }
    static let downloadingRadio = "Downloading radio"
    static func downloadingRadioOf(_ name: some CustomStringConvertible) -> String { "Downloading \(name) radio" }
    static func couldntDownloadRadio(_ name: some CustomStringConvertible) -> String { "Couldn't download \(name) radio" }
    static func downloadedRadioOf(_ name: some CustomStringConvertible) -> String { "Downloaded \(name) radio" }
    static let radioDownloaded = "Radio downloaded"
    static let radioWaiting = "Radio, waiting"
    static let radioWaitingWiFi = "Radio, waiting for Wi-Fi"
    static let radioFull = "Radio, no space left"
    static let radioStuck = "Some of the radio's songs couldn't be downloaded"

    // Playlists
    static let newPlaylist = "New Playlist"
    static let newPlaylistMenu = "New Playlist…"
    static let pickSongs = "Pick some songs"
    static let firstPlaylist = "Make your first playlist"
    static let noSongsYet = "No songs yet"
    static let pickToStart = "Pick a few songs to start"
    static let addMoreOrName = "Add more, or name it"
    static let giveName = "Give it a name"
    static let playlistName = "Playlist name"
    static let makePlaylist = "Make Playlist"
    static let findSong = "Find a song"
    static let showOthers = "Show other songs"
    static let addIt = "Add it to the playlist"
    static let addsIt = "Adds it to the playlist"
    static let takeOut = "Take it out"
    static let takesOut = "Takes it out of the playlist"
    static func songAdded(_ title: some CustomStringConvertible) -> String { "\(title) added" }
    static func made(_ title: some CustomStringConvertible) -> String { "Made \(title)" }
    static let addToPlaylist = "Add to Playlist"
    static let addToPlaylistMenu = "Add to Playlist…"
    static func addedTo(_ title: some CustomStringConvertible) -> String { "Added to \(title)" }
    static func songsAddedTo(_ songs: some CustomStringConvertible, _ title: some CustomStringConvertible) -> String { "\(songs) added to \(title)" }
    static func alreadyIn(_ title: some CustomStringConvertible) -> String { "Already in \(title)" }
    static let removeFromPlaylist = "Remove from Playlist"
    static func removedFrom(_ title: some CustomStringConvertible) -> String { "Removed from \(title)" }
    static let editSongs = "Edit Songs"
    static let rename = "Rename"
    static let renameMenu = "Rename…"
    static let renamePlaylist = "Rename Playlist"
    static let delete = "Delete"
    static let deletePlaylist = "Delete Playlist"
    static let deletePlaylistMenu = "Delete Playlist…"
    static func deleteQuestion(_ title: some CustomStringConvertible) -> String { "Delete \(title)?" }
    static let deleteWhy = "It's deleted from Plex too. The songs stay in your library."
    static func deleted(_ title: some CustomStringConvertible) -> String { "\(title) deleted" }
    static let cantMakePlaylists = "This server doesn't let you make playlists"
    static let cantChangePlaylist = "Plex doesn't let you change this playlist"
    static let playlistGone = "That playlist isn't in Plex any more"
    static let playlistChanged = "It was changed on another device, so try again"
    static let couldntSave = "That couldn't be saved"

    // Downloads
    static let download = "Download"
    static let downloading = "Downloading"
    static func downloadedThing(_ title: some CustomStringConvertible) -> String { "Downloaded \(title)" }
    static let downloads = "Downloads"
    static func isDownloaded(_ what: some CustomStringConvertible) -> String { "\(what) downloaded" }
    static func ofDownloaded(_ n: some CustomStringConvertible, _ all: some CustomStringConvertible) -> String { "\(n) of \(all) downloaded" }
    static let removeDownload = "Remove Download"
    static let stopDownloading = "Stop Downloading"
    static let waiting = "Waiting"
    static let waitingWiFi = "Waiting for Wi-Fi"
    static let noSpace = "No space left"
    static let couldntFinish = "Couldn't finish"
    static let couldntDownload = "Couldn't be downloaded"
    static let someCouldntDownload = "Some songs couldn't be downloaded"

    // Speakers
    static let speakers = "Speakers"
    static let playOn = "Play on"
    static let playHereToo = "Play here too"
    static let stopHere = "Stop here"
    static let chooseSpeaker = "Choose where it plays"
    static func playingOn(_ names: some CustomStringConvertible) -> String { "Playing on \(names)" }
    static let playingInAnotherRoom = "Playing in another room"
    static func thisDevice(_ device: some CustomStringConvertible) -> String { "This \(device)" }
    static func volume(_ n: some CustomStringConvertible) -> String { "Volume \(n)" }
    static let airPlay = "AirPlay"
    static func cantReachRoom(_ name: some CustomStringConvertible) -> String { "Can't reach \(name)." }
    static func cantReachRoomPaused(_ name: some CustomStringConvertible, _ device: some CustomStringConvertible) -> String { "Can't reach \(name). Paused on this \(device)." }
    static func cantPlaySong(_ name: some CustomStringConvertible) -> String { "\(name) couldn't play this song." }
    static func wontLetIn(_ name: some CustomStringConvertible, _ device: some CustomStringConvertible) -> String { "Your Plex server wouldn't let \(name) in. Paused on this \(device)." }
    static func playingElse(_ name: some CustomStringConvertible, _ device: some CustomStringConvertible) -> String { "\(name) is playing something else. Paused on this \(device)." }

    // Settings
    static let downloadsAndData = "Downloads and data"
    static let offline = "Offline"
    static let offlineWhy = "Only what you've downloaded"
    static let noConnection = "No connection"
    static let smallerSongs = "Smaller songs on mobile data"
    static let downloadOnMobile = "Download on mobile data"
    static let removeAll = "Remove all"
    static let removeAllQuestion = "Remove every download?"
    static let removeAllWhy = "This covers all your libraries. Nothing on your server changes."
    static let show = "Show"
    static let popularSongs = "Popular songs"
    static let onArtistPage = "On an artist's page"
    static let playbackLog = "Playback log"
    static let playbackLogWhy = "Slow starts and silences, to help find out why. It stays on this device until you share it."
    static let playbackLogFile = "Monorail playback log"
    static let share = "Share"
    static let tabs = "Tabs"
    static let tabsMost = "Tabs (3 max)"
    static let tabsFull = "Three fit beside Home. Switch one off first."
    static func libraryIs(_ name: some CustomStringConvertible, _ more: some CustomStringConvertible) -> String { "Library, \(name), \(more)" }
    static let showLibraries = "Show every library"
    static let showsLibraries = "Shows every library"
    static let hideLibraries = "Hide the other libraries"
    static let hidesLibraries = "Hides the other libraries"
    static let sharedWithYou = "Shared with you"
    static let cantBeReached = "Can't be reached"
    static let hasToBeOn = "It has to be on for its libraries to show."
    static let changingLibrary = "Changing library stops the music and empties the queue."
    static let signOutQuestion = "Sign out of Plex?"
    static let signOutWhy = "The music stops. Nothing on your server changes."
    static let signOutWhyDownloads = "The music stops and your downloads are removed. Nothing on your server changes."

    // Updates
    static let updateReady = "Update ready"
    static let updateWaiting = "An update is ready"
    static let updateWhenQuit = "It installs when you quit."
    static let updateCloses = "Monorail closes to install it."
    static let updateNow = "Update"
    static let restart = "Restart"
    static let updateFailed = "The update couldn't be installed"

    // The Mac's menus
    static let aboutApp = "About Monorail"
    static let checkForUpdates = "Check for Updates…"
    static let settingsMenu = "Settings…"
    static let hideApp = "Hide Monorail"
    static let quitApp = "Quit Monorail"
    static let viewMenu = "View"
    static let largerCovers = "Larger Covers"
    static let smallerCovers = "Smaller Covers"
    static let songMenu = "Song"
    static let windowMenu = "Window"
    static let minimize = "Minimize"
    static let zoom = "Zoom"

    // iPhone's Spotlight search
    static func spotlightArtist(_ albums: some CustomStringConvertible) -> String { "Artist, \(albums)" }
    static func spotlightAlbum(_ artist: some CustomStringConvertible) -> String { "Album, \(artist)" }
    static func spotlightPlaylist(_ songs: some CustomStringConvertible) -> String { "Playlist, \(songs)" }
    static func spotlightCollection(_ albums: some CustomStringConvertible) -> String { "Collection, \(albums)" }
}
