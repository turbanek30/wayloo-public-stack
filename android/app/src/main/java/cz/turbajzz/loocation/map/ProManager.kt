package cz.turbajzz.loocation.map

import android.app.Activity
import android.app.Application
import com.revenuecat.purchases.CustomerInfo
import com.revenuecat.purchases.Offerings
import com.revenuecat.purchases.Package
import com.revenuecat.purchases.PurchaseParams
import com.revenuecat.purchases.Purchases
import com.revenuecat.purchases.PurchasesConfiguration
import com.revenuecat.purchases.awaitCustomerInfo
import com.revenuecat.purchases.awaitOfferings
import com.revenuecat.purchases.awaitPurchase
import com.revenuecat.purchases.awaitRestore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

object ProManager {

    private val _isPro = MutableStateFlow(false)
    val isPro: StateFlow<Boolean> = _isPro.asStateFlow()

    private var configured = false

    fun configure(application: Application, apiKey: String) {
        if (apiKey.isBlank() || configured) return
        Purchases.configure(
            PurchasesConfiguration.Builder(application, apiKey).build()
        )
        configured = true
    }

    suspend fun checkProStatus() {
        if (!configured) return
        try {
            val info = Purchases.sharedInstance.awaitCustomerInfo()
            _isPro.value = hasActiveProEntitlement(info)
        } catch (_: Exception) {}
    }

    suspend fun getOfferings(): Offerings? {
        if (!configured) return null
        return try { Purchases.sharedInstance.awaitOfferings() } catch (_: Exception) { null }
    }

    suspend fun purchase(activity: Activity, pkg: Package): Boolean {
        if (!configured) return false
        return try {
            val params = PurchaseParams.Builder(activity, pkg).build()
            val result = Purchases.sharedInstance.awaitPurchase(params)
            _isPro.value = hasActiveProEntitlement(result.customerInfo)
            true
        } catch (_: Exception) { false }
    }

    suspend fun restorePurchases(): Boolean {
        if (!configured) return false
        return try {
            val info = Purchases.sharedInstance.awaitRestore()
            _isPro.value = hasActiveProEntitlement(info)
            _isPro.value
        } catch (_: Exception) { false }
    }

    private fun hasActiveProEntitlement(info: CustomerInfo): Boolean =
        info.entitlements["Pro"]?.isActive == true
            || info.entitlements["pro"]?.isActive == true
}
