import { BrowserRouter, Routes, Route, Navigate } from 'react-router-dom'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { useEffect } from 'react'
import { AppShell } from './components/layout/AppShell'
import { LoginPage } from './pages/auth/LoginPage'
import { ResetPasswordPage } from './pages/auth/ResetPasswordPage'
import { ChangePasswordPage } from './pages/auth/ChangePasswordPage'
import { DashboardPage } from './pages/dashboard/DashboardPage'
import { OrdersPage } from './pages/orders/OrdersPage'
import { NewOrderPage } from './pages/orders/NewOrderPage'
import { OrderDetailPage } from './pages/orders/OrderDetailPage'
import { FulfillmentPage } from './pages/orders/FulfillmentPage'
import { WaybillPage } from './pages/waybill/WaybillPage'
import { WaybillBatchDetailPage } from './pages/waybill/WaybillBatchDetailPage'
import { InventoryPage } from './pages/inventory/InventoryPage'
import { HoldingQueuePage } from './pages/holding/HoldingQueuePage'
import { CustomersPage } from './pages/customers/CustomersPage'
import { CustomerDetailPage } from './pages/customers/CustomerDetailPage'
import { ReportsPage } from './pages/reports/ReportsPage'
import { SettingsPage } from './pages/settings/SettingsPage'
import { StaffPage } from './pages/settings/StaffPage'
import { StaffDetailPage } from './pages/settings/StaffDetailPage'
import { LeaveRequestsPage } from './pages/settings/LeaveRequestsPage'
import { MyLeavePage } from './pages/settings/MyLeavePage'
import { MyProfilePage } from './pages/settings/MyProfilePage'
import { MyDisciplinaryPage } from './pages/settings/MyDisciplinaryPage'
import { BusinessesPage } from './pages/settings/BusinessesPage'
import { WarehousesPage } from './pages/settings/WarehousesPage'
import { ProductsPage } from './pages/settings/ProductsPage'
import { AccountingPage } from './pages/accounting/AccountingPage'
import { MyBusinessExpensesPage } from './pages/accounting/MyBusinessExpensesPage'
import { SalesAnalyticsPage } from './pages/analytics/SalesAnalyticsPage'
import { DocumentsPage } from './pages/documents/DocumentsPage'
import { EditOrderPage } from './pages/orders/EditOrderPage'
import { AlertsPage } from './pages/settings/AlertsPage'
import { DeleteOrdersPage } from './pages/settings/DeleteOrdersPage'
import { DeleteStaffPage } from './pages/settings/DeleteStaffPage'
import { DeletedOrderAuditPage } from './pages/settings/DeletedOrderAuditPage'
import { AttendancePage } from './pages/settings/AttendancePage'
import { useAuthStore } from './stores/authStore'
import { accessFor } from './hooks/useStaff'
import { canOpenInventory } from './lib/inventoryAccess'
import { useAppStore } from './stores/appStore'
import { getQueuedActions, removeQueuedAction } from './lib/offline'
import { supabase } from './lib/supabase'
import { PWAUpdateBanner } from './components/ui/PWAUpdateBanner'
import { syncServerClock } from './lib/lagosTime'

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      retry: 1,
      // Refetch whenever the app regains focus so every device shows
      // the current database state (deletions on the CEO's phone must
      // reach an officer's already-open dashboard)
      refetchOnWindowFocus: true,
      refetchOnReconnect: true,
      staleTime: 30000,
    },
  },
})

function ProtectedRoute({ children }) {
  const { user } = useAuthStore()
  if (!user) return <Navigate to="/login" replace />
  // Temporary-password logins must set a real password first
  if (user.must_change_password) return <Navigate to="/change-password" replace />
  return children
}

// Areas the CEO can switch on/off per staff member (App Access grid).
// Gating the route means a hidden area stays unreachable by direct URL.
function RequireAccess({ area, children }) {
  const { user } = useAuthStore()
  if (!accessFor(user).includes(area)) return <Navigate to="/" replace />
  // Stock & inventory: only CEO/Super Admin, Operations Manager and the
  // Inventory officer, even if the area was ticked for someone else
  if (area === 'inventory' && !canOpenInventory(user)) return <Navigate to="/" replace />
  return children
}

function AppInit() {
  const { setOnline, setOfflineQueueCount } = useAppStore()

  // Keep the app's clock in step with the real time, even if a phone's
  // own clock is set wrong
  useEffect(() => {
    syncServerClock()
    const id = setInterval(syncServerClock, 30 * 60 * 1000)
    const onFocus = () => { if (document.visibilityState === 'visible') syncServerClock() }
    document.addEventListener('visibilitychange', onFocus)
    return () => { clearInterval(id); document.removeEventListener('visibilitychange', onFocus) }
  }, [])

  useEffect(() => {
    async function syncOfflineQueue() {
      const actions = await getQueuedActions()
      setOfflineQueueCount(actions.length)
      for (const action of actions) {
        try {
          if (action.type === 'update_order_status') {
            const { id, status, extra = {} } = action.payload
            await supabase.from('orders').update({ status, ...extra }).eq('id', id)
            await removeQueuedAction(action.id)
          }
        } catch {
          // Will retry on next online event
        }
      }
      setOfflineQueueCount(0)
      queryClient.invalidateQueries()
    }

    function handleOnline() {
      setOnline(true)
      syncOfflineQueue()
    }
    function handleOffline() {
      setOnline(false)
    }

    window.addEventListener('online', handleOnline)
    window.addEventListener('offline', handleOffline)
    setOnline(navigator.onLine)
    if (navigator.onLine) syncOfflineQueue()

    return () => {
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('offline', handleOffline)
    }
  }, [setOnline, setOfflineQueueCount])

  return null
}

export default function App() {
  const { user } = useAuthStore()

  return (
    <QueryClientProvider client={queryClient}>
      <BrowserRouter>
        <PWAUpdateBanner />
        <AppInit />
        <Routes>
          <Route path="/login" element={user ? <Navigate to="/" replace /> : <LoginPage />} />
          <Route path="/reset-password" element={<ResetPasswordPage />} />
          <Route path="/change-password" element={user ? <ChangePasswordPage /> : <Navigate to="/login" replace />} />
          <Route element={<ProtectedRoute><AppShell /></ProtectedRoute>}>
            <Route path="/" element={<DashboardPage />} />
            <Route path="/orders" element={<OrdersPage />} />
            <Route path="/orders/new" element={<NewOrderPage />} />
            <Route path="/orders/:id" element={<OrderDetailPage />} />
            <Route path="/fulfillment" element={<RequireAccess area="fulfillment"><FulfillmentPage /></RequireAccess>} />
            <Route path="/waybill" element={<RequireAccess area="waybill"><WaybillPage /></RequireAccess>} />
            <Route path="/waybill/batches/:id" element={<RequireAccess area="waybill"><WaybillBatchDetailPage /></RequireAccess>} />
            <Route path="/inventory" element={<RequireAccess area="inventory"><InventoryPage /></RequireAccess>} />
            <Route path="/my-stock" element={<RequireAccess area="inventory"><Navigate to="/inventory?tab=products" replace /></RequireAccess>} />
            <Route path="/holding" element={<HoldingQueuePage />} />
            <Route path="/customers" element={<RequireAccess area="customers"><CustomersPage /></RequireAccess>} />
            <Route path="/customers/:id" element={<RequireAccess area="customers"><CustomerDetailPage /></RequireAccess>} />
            <Route path="/reports" element={<RequireAccess area="reports"><ReportsPage /></RequireAccess>} />
            <Route path="/documents" element={<RequireAccess area="documents"><DocumentsPage /></RequireAccess>} />
            <Route path="/accounting" element={<AccountingPage />} />
            <Route path="/my-expenses" element={<MyBusinessExpensesPage />} />
            <Route path="/analytics" element={<RequireAccess area="analytics"><SalesAnalyticsPage /></RequireAccess>} />
            <Route path="/settings" element={<SettingsPage />} />
            <Route path="/settings/staff" element={<StaffPage />} />
            <Route path="/settings/staff/:id" element={<StaffDetailPage />} />
            <Route path="/settings/leave-requests" element={<LeaveRequestsPage />} />
            <Route path="/settings/leave" element={<MyLeavePage />} />
            <Route path="/settings/profile" element={<MyProfilePage />} />
            <Route path="/my-warnings" element={<MyDisciplinaryPage />} />
            <Route path="/settings/businesses" element={<BusinessesPage />} />
            <Route path="/settings/warehouses" element={<WarehousesPage />} />
            <Route path="/settings/products" element={<ProductsPage />} />
            <Route path="/settings/alerts" element={<AlertsPage />} />
            <Route path="/settings/delete-orders" element={<DeleteOrdersPage />} />
            <Route path="/settings/delete-staff" element={<DeleteStaffPage />} />
            <Route path="/settings/deleted-audit" element={<DeletedOrderAuditPage />} />
            <Route path="/settings/attendance" element={<AttendancePage />} />
            <Route path="/orders/:id/edit" element={<EditOrderPage />} />
          </Route>
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </BrowserRouter>
    </QueryClientProvider>
  )
}
