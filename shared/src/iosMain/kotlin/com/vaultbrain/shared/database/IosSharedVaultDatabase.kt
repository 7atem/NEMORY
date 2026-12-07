package com.vaultbrain.shared.database

import androidx.room.Room
import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.coroutines.Dispatchers
import platform.Foundation.NSDocumentDirectory
import platform.Foundation.NSFileManager
import platform.Foundation.NSFileProtectionComplete
import platform.Foundation.NSFileProtectionKey
import platform.Foundation.NSURLIsExcludedFromBackupKey
import platform.Foundation.NSUserDomainMask

/**
 * Builds the shared Room database for iOS, stored in the app documents
 * directory with the bundled SQLite driver.
 *
 * Applies `NSURLIsExcludedFromBackupKey` (no iCloud backup) and
 * `NSFileProtectionComplete` (hardware-backed Secure Enclave encryption while
 * the device is locked) to the database files.
 */
@OptIn(ExperimentalForeignApi::class)
fun getSharedVaultDatabase(): SharedVaultDatabase {
    val fileManager = NSFileManager.defaultManager
    val documentDirectory = fileManager.URLForDirectory(
        directory = NSDocumentDirectory,
        inDomain = NSUserDomainMask,
        appropriateForURL = null,
        create = true,
        error = null,
    ) ?: error("Unable to resolve iOS documents directory")

    // Prevent local vault database from being uploaded to iCloud Backup.
    documentDirectory.setResourceValue(true, forKey = NSURLIsExcludedFromBackupKey, error = null)

    val dbDirPath = "${documentDirectory.path}/nemory_db"
    val protectionAttrs = mapOf<Any?, Any?>(
        NSFileProtectionKey to NSFileProtectionComplete
    )
    if (!fileManager.fileExistsAtPath(dbDirPath)) {
        fileManager.createDirectoryAtPath(
            dbDirPath,
            withIntermediateDirectories = true,
            attributes = protectionAttrs,
            error = null
        )
    } else {
        fileManager.setAttributes(protectionAttrs, ofItemAtPath = dbDirPath, error = null)
    }

    // Keep existing database path for backwards compatibility and harden its file protection.
    val dbPath = "${documentDirectory.path}/shared_vault.db"
    listOf(dbPath, "$dbPath-wal", "$dbPath-shm").forEach { path ->
        if (fileManager.fileExistsAtPath(path)) {
            fileManager.setAttributes(protectionAttrs, ofItemAtPath = path, error = null)
        }
    }

    return Room.databaseBuilder<SharedVaultDatabase>(
        name = dbPath,
        factory = { SharedVaultDatabaseConstructor.initialize() },
    )
        .setDriver(BundledSQLiteDriver())
        .setQueryCoroutineContext(Dispatchers.Default)
        .build()
}
