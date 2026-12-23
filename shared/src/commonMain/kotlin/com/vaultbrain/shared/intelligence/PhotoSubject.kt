package com.vaultbrain.shared.intelligence

/** Names what a photo shows, from the labels Apple's Vision framework gives an image. */
object PhotoSubject {
    /** Checked in order: what a person would name first comes before its surroundings. */
    private val subjects = listOf(
        "Receipt" to setOf("receipt"),
        "Payment Card" to setOf("credit_card"),
        "Passport" to setOf("passport"),
        "Medicine" to setOf("medicine", "syringe"),
        "Ticket" to setOf("ticket"),
        "Cat" to setOf("cat", "adult_cat", "kitten"),
        "Dog" to setOf("dog"),
        "Food" to setOf("food", "dessert", "fruit", "vegetable", "meat", "seafood", "baked_goods"),
        "Drink" to setOf("drink", "coffee", "tea_drink", "juice"),
        "People" to setOf("people", "adult", "child", "baby", "teen", "crowd", "bride", "groom"),
        "Animal" to setOf("animal", "bird", "fish", "insect"),
        "Car" to setOf("car", "automobile", "suv", "truck", "van"),
        "Vehicle" to setOf("vehicle", "motorcycle", "bicycle", "airplane", "boat", "train", "bus"),
        "Flowers" to setOf("flower", "bouquet", "flower_arrangement"),
        "Handwritten Note" to setOf("handwriting", "sticky_note", "whiteboard"),
        "Document" to setOf("document", "printed_page"),
        "Artwork" to setOf("painting", "art", "illustrations", "statue"),
    )
    private val scenes = listOf(
        "Beach" to setOf("beach", "shore"),
        "Sunset" to setOf("sunset_sunrise"),
        "Sea" to setOf("ocean", "lake", "river", "water_body"),
        "Mountains" to setOf("mountain", "canyon", "cliff", "hill"),
        "City" to setOf("cityscape", "skyscraper", "street", "building"),
        "Home" to setOf("interior_room", "living_room", "bedroom", "kitchen_room", "furniture"),
        "Plants" to setOf("plant", "tree", "garden", "forest"),
        "Landscape" to setOf("land", "sky", "outdoor"),
    )

    /**
     * [labels] are the ones Vision is sure about. Scenes are ignored when the image is full of
     * text: a dark chat screenshot is otherwise taken for a night sky.
     */
    fun name(labels: List<String>, hasMuchText: Boolean): String? {
        val found = labels.toSet()
        val candidates = if (hasMuchText) subjects else subjects + scenes
        return candidates.firstOrNull { (_, names) -> names.any { it in found } }?.first
    }
}
