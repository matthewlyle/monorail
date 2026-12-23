package com.matthewlyle.tinytunes

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The sign-in, locked with a key that never leaves the phone's secure store. It can be read while the phone is locked, because music starts then too. */
class Safe(context: Context, private val name: String) {
    private val file = File(context.noBackupFilesDir, name)
    private val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun key(): SecretKey = store.getKey(name, null) as? SecretKey ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
        init(KeyGenParameterSpec.Builder(name, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        generateKey()
    }

    fun load(): Account? = runCatching {
        val b = file.readBytes()
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12)) }
        json.decodeFromString<Account>(String(c.doFinal(b, 12, b.size - 12)))
    }.getOrNull()

    fun save(a: Account) {
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val t = File(file.path + ".part")
        t.writeBytes(c.iv + c.doFinal(json.encodeToString(Account.serializer(), a).toByteArray()))
        t.renameTo(file)
    }

    fun forget() { file.delete(); store.deleteEntry(name) }
}
