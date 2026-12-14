package cz.turbajzz.loocation.ui.components

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Apartment
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Fastfood
import androidx.compose.material.icons.filled.Hotel
import androidx.compose.material.icons.filled.LocalCafe
import androidx.compose.material.icons.filled.LocalLibrary
import androidx.compose.material.icons.filled.LocalMall
import androidx.compose.material.icons.filled.LocalParking
import androidx.compose.material.icons.filled.Park
import androidx.compose.material.icons.filled.Restaurant
import androidx.compose.material.icons.filled.Wc
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.ToiletType
import cz.turbajzz.loocation.models.VenueType

/** Icon for a place type; the map markers draw the same glyphs. */
val ToiletType.icon: ImageVector
    get() = when (this) {
        ToiletType.PUBLIC -> Icons.Filled.Wc
        ToiletType.CAFE -> Icons.Filled.LocalCafe
        ToiletType.MALL -> Icons.Filled.LocalMall
        ToiletType.RESTAURANT -> Icons.Filled.Restaurant
        ToiletType.PARKING -> Icons.Filled.LocalParking
        ToiletType.HOTEL -> Icons.Filled.Hotel
        ToiletType.FASTFOOD -> Icons.Filled.Fastfood
        ToiletType.OTHER -> Icons.Filled.Apartment
    }

@get:StringRes
val ToiletType.labelRes: Int
    get() = when (this) {
        ToiletType.PUBLIC -> R.string.toilet_type_public
        ToiletType.CAFE -> R.string.toilet_type_cafe
        ToiletType.MALL -> R.string.toilet_type_mall
        ToiletType.RESTAURANT -> R.string.toilet_type_restaurant
        ToiletType.PARKING -> R.string.toilet_type_parking
        ToiletType.HOTEL -> R.string.toilet_type_hotel
        ToiletType.FASTFOOD -> R.string.toilet_type_fastfood
        ToiletType.OTHER -> R.string.toilet_type_other
    }

/** `ToiletType.label` is the English API name; this is what the user should read. */
@Composable
fun ToiletType.localizedLabel(): String = stringResource(labelRes)

/** Icon for a venue; a map marker with a venue draws it instead of the type icon. */
val VenueType.icon: ImageVector
    get() = when (this) {
        VenueType.LIBRARY -> Icons.Filled.LocalLibrary
        VenueType.PARK -> Icons.Filled.Park
        VenueType.REST_AREA -> Icons.Filled.DirectionsCar
    }

@get:StringRes
val VenueType.labelRes: Int
    get() = when (this) {
        VenueType.LIBRARY -> R.string.venue_library
        VenueType.PARK -> R.string.venue_park
        VenueType.REST_AREA -> R.string.venue_rest_area
    }

@Composable
fun VenueType.localizedLabel(): String = stringResource(labelRes)

/** Rounded tile with the type's icon, used as the leading visual of a place. */
@Composable
fun ToiletTypeBadge(
    type: ToiletType,
    modifier: Modifier = Modifier,
    size: Dp = 44.dp,
    venue: VenueType? = null
) {
    Box(
        modifier = modifier
            .size(size)
            .background(
                MaterialTheme.colorScheme.primaryContainer,
                RoundedCornerShape(size * 0.3f)
            ),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = venue?.icon ?: type.icon,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onPrimaryContainer,
            modifier = Modifier.size(size * 0.52f)
        )
    }
}
