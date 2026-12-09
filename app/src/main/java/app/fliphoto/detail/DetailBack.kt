package app.fliphoto.detail

/** What one press of back (key, gesture or an on-screen back button) does on a detail page. */
internal enum class DetailBackStep {
    /** The shooting-details card is up: put it away. */
    HideInfo,
    /** The picture is zoomed in: ease it back to its resting size (the page stays). */
    ZoomOut,
    /** Leave the page. */
    Close,
}

/**
 * One back press, peeled from the top: the details card, then the zoom, then the page itself.
 * The same order for the timeline detail, the photo-wheel detail and (without a card) the
 * comparison page, whichever way back was asked for.
 */
internal fun detailBackStep(infoShown: Boolean, zoomed: Boolean): DetailBackStep = when {
    infoShown -> DetailBackStep.HideInfo
    zoomed -> DetailBackStep.ZoomOut
    else -> DetailBackStep.Close
}
