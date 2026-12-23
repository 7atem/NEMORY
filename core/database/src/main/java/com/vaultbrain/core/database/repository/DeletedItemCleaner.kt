package com.vaultbrain.core.database.repository

/**
 * Removes what an item left outside the database (its photo, its search vectors) once the item
 * itself is deleted. Implementations must not throw: the item is already gone.
 */
interface DeletedItemCleaner {
    /** [unusedMediaUri] is the item's stored file, or null when it had none or another item uses it. */
    suspend fun onItemDeleted(itemId: String, unusedMediaUri: String?)
}
