@file:OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)

package app.fliphoto.stage

import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import app.fliphoto.R

/** Serif for running numbers and the yearbook's subtitles (regular and italic). */
val InstrumentSerif = FontFamily(
    Font(R.font.instrument_serif_regular, FontWeight.Normal, FontStyle.Normal),
    Font(R.font.instrument_serif_italic, FontWeight.Normal, FontStyle.Italic),
)

/** Heavy display serif for years and dates; a variable font, weight pinned through its axis. */
val PlayfairDisplay = FontFamily(
    playfair(FontWeight.Normal, 400),
    playfair(FontWeight.Medium, 500),
    playfair(FontWeight.SemiBold, 650),
    playfair(FontWeight.Bold, 760),
    playfair(FontWeight.ExtraBold, 850),
    playfair(FontWeight.Black, 900),
)

private fun playfair(weight: FontWeight, axis: Int): Font = Font(
    resId = R.font.playfair_display,
    weight = weight,
    variationSettings = FontVariation.Settings(FontVariation.weight(axis)),
)
