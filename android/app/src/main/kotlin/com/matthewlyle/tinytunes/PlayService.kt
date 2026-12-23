package com.matthewlyle.tinytunes

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture

/** Keeps the music going while the app is out of sight, and gives Android what its own player shows. */
@OptIn(UnstableApi::class)
class PlayService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).setAction("room"), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        session = MediaSession.Builder(this, music.player.front).setSessionActivity(open).build()
        setMediaNotificationProvider(androidx.media3.session.DefaultMediaNotificationProvider(this).apply { setSmallIcon(R.drawable.ic_note) })
    }
    override fun onGetSession(info: MediaSession.ControllerInfo) = session
    /** Swiped away from the list of open apps: music that's playing carries on. */
    override fun onTaskRemoved(intent: Intent?) { if (!music.player.playing) { music.player.exo.pause(); music.player.report(quitting = true); stopSelf() } }
    override fun onDestroy() { session?.release(); session = null; controller = null; super.onDestroy() }

    companion object {
        private var controller: ListenableFuture<MediaController>? = null
        /** Android starts the service, and a notification with it, once something is connected and playing. */
        fun begin(c: Context) { if (controller == null) controller = MediaController.Builder(c, SessionToken(c, ComponentName(c, PlayService::class.java))).buildAsync() }
    }
}
