'use client'

import { useState, useEffect, useRef } from 'react'
import {
  generateUPILink,
  getAllPaymentLinks,
  formatINR,
  generateTransactionRef,
  getMobilePlatform,
  type PaymentDetails,
  UPI_CONFIG,
  loadUpiConfig,
} from '@/lib/upi-payment'
import { QRCodeSVG } from 'qrcode.react'
import { AnimatePresence, m } from '@/lib/motion'
import {
  CreditCard,
  Smartphone,
  QrCode,
  CheckCircle2,
  Clock,
  Copy,
  ExternalLink,
  IndianRupee,
} from 'lucide-react'

interface UPIPaymentProps {
  amount: number
  studentId: string
  studentName: string
  description: string
  onPaymentInitiated?: (transactionRef: string) => void
  onPaymentConfirmed?: (transactionId: string) => void
}

export function UPIPayment({
  amount,
  studentId,
  studentName,
  description,
  onPaymentInitiated,
  onPaymentConfirmed,
}: UPIPaymentProps) {
  const isMountedRef = useRef(false)
  const copiedTimeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const confirmationTimeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const [platform, setPlatform] = useState<'ios' | 'android' | 'other'>('other')
  const [transactionRef, setTransactionRef] = useState('')
  const [showQR, setShowQR] = useState(false)
  const [copied, setCopied] = useState(false)
  const [upiId, setUpiId] = useState(UPI_CONFIG.merchantId)
  const [paymentStarted, setPaymentStarted] = useState(false)
  const [confirmationStep, setConfirmationStep] = useState(false)
  const [transactionId, setTransactionId] = useState('')

  useEffect(() => {
    isMountedRef.current = true
    setPlatform(getMobilePlatform())
    setTransactionRef(generateTransactionRef())

    return () => {
      isMountedRef.current = false
      if (copiedTimeoutRef.current) {
        clearTimeout(copiedTimeoutRef.current)
        copiedTimeoutRef.current = null
      }
      if (confirmationTimeoutRef.current) {
        clearTimeout(confirmationTimeoutRef.current)
        confirmationTimeoutRef.current = null
      }
    }
  }, [])

  const paymentDetails: PaymentDetails = {
    amount,
    studentId,
    studentName,
    description,
  }

  const links = getAllPaymentLinks(paymentDetails)

  const handlePayNow = (appType: 'gpay' | 'phonepe' | 'paytm' | 'upi') => {
    setPaymentStarted(true)
    onPaymentInitiated?.(transactionRef)

    const linkMap = {
      gpay: links.gpay,
      phonepe: links.phonepe,
      paytm: links.paytm,
      upi: links.upi,
    }

    window.location.href = linkMap[appType]

    // Show confirmation step after delay
    if (confirmationTimeoutRef.current) {
      clearTimeout(confirmationTimeoutRef.current)
    }

    confirmationTimeoutRef.current = setTimeout(() => {
      if (isMountedRef.current) {
        setConfirmationStep(true)
      }
    }, 2000)
  }

  useEffect(() => {
    let active = true
    loadUpiConfig().then((config) => {
      if (active) setUpiId(config.merchantId)
    })
    return () => {
      active = false
    }
  }, [])

  const handleCopyUPI = async () => {
    try {
      await navigator.clipboard.writeText(upiId)
      setCopied(true)

      if (copiedTimeoutRef.current) {
        clearTimeout(copiedTimeoutRef.current)
      }

      copiedTimeoutRef.current = setTimeout(() => {
        if (isMountedRef.current) {
          setCopied(false)
        }
      }, 2000)
    } catch (err) {
      console.error('Failed to copy:', err)
    }
  }

  const handleConfirmPayment = () => {
    if (transactionId.trim()) {
      onPaymentConfirmed?.(transactionId)
    }
  }

  if (confirmationStep) {
    return (
      <m.div
        initial={{ opacity: 0, y: 20 }}
        animate={{ opacity: 1, y: 0 }}
        className="bg-white dark:bg-gray-800 rounded-2xl p-6 shadow-xl max-w-md mx-auto"
      >
        <div className="text-center mb-6">
          <div className="w-16 h-16 bg-amber-100 dark:bg-amber-900/30 rounded-full flex items-center justify-center mx-auto mb-4">
            <Clock className="w-8 h-8 text-amber-600" />
          </div>
          <h3 className="text-xl font-semibold text-gray-900 dark:text-white">
            Confirm Your Payment
          </h3>
          <p className="text-gray-600 dark:text-gray-400 mt-2">
            Please enter your UPI transaction ID to confirm payment
          </p>
        </div>

        <div className="space-y-4">
          <div className="bg-gray-50 dark:bg-gray-700/50 rounded-xl p-4">
            <div className="flex justify-between items-center">
              <span className="text-gray-600 dark:text-gray-400">Amount Paid</span>
              <span className="text-xl font-bold text-gray-900 dark:text-white">
                {formatINR(amount)}
              </span>
            </div>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2">
              UPI Transaction ID / UTR Number
            </label>
            <input
              type="text"
              value={transactionId}
              onChange={(e) => setTransactionId(e.target.value)}
              placeholder="Enter transaction ID from your UPI app"
              className="w-full px-4 py-3 rounded-xl border border-gray-300 dark:border-gray-600 bg-white dark:bg-gray-700 text-gray-900 dark:text-white focus:ring-2 focus:ring-blue-500 focus:border-transparent"
            />
          </div>

          <button
            onClick={handleConfirmPayment}
            disabled={!transactionId.trim()}
            className="w-full py-3 px-4 bg-gradient-to-r from-green-500 to-emerald-600 text-white rounded-xl font-semibold disabled:opacity-50 disabled:cursor-not-allowed hover:shadow-lg transition-all duration-300"
          >
            Confirm Payment
          </button>

          <button
            onClick={() => setConfirmationStep(false)}
            className="w-full py-3 px-4 text-gray-600 dark:text-gray-400 hover:text-gray-800 dark:hover:text-gray-200"
          >
            ← Go Back
          </button>
        </div>
      </m.div>
    )
  }

  return (
    <m.div
      initial={{ opacity: 0, y: 20 }}
      animate={{ opacity: 1, y: 0 }}
      className="bg-white dark:bg-gray-800 rounded-2xl p-6 shadow-xl max-w-md mx-auto"
    >
      {/* Header */}
      <div className="text-center mb-6">
        <div className="w-16 h-16 bg-gradient-to-br from-blue-500 to-purple-600 rounded-full flex items-center justify-center mx-auto mb-4">
          <IndianRupee className="w-8 h-8 text-white" />
        </div>
        <h3 className="text-xl font-semibold text-gray-900 dark:text-white">
          Pay Tuition Fee
        </h3>
        <p className="text-gray-600 dark:text-gray-400 mt-1">{description}</p>
      </div>

      {/* Amount */}
      <div className="bg-gradient-to-r from-blue-50 to-purple-50 dark:from-blue-900/20 dark:to-purple-900/20 rounded-xl p-4 mb-6">
        <div className="text-center">
          <span className="text-sm text-gray-600 dark:text-gray-400">Amount to Pay</span>
          <div className="text-3xl font-bold text-gray-900 dark:text-white mt-1">
            {formatINR(amount)}
          </div>
        </div>
      </div>

      {/* UPI ID */}
      <div className="bg-gray-50 dark:bg-gray-700/50 rounded-xl p-4 mb-6">
        <div className="flex items-center justify-between">
          <div>
            <span className="text-sm text-gray-600 dark:text-gray-400">UPI ID</span>
            <div className="font-mono text-gray-900 dark:text-white font-medium">
              {upiId}
            </div>
          </div>
          <button
            onClick={handleCopyUPI}
            className="p-2 rounded-lg bg-gray-200 dark:bg-gray-600 hover:bg-gray-300 dark:hover:bg-gray-500 transition-colors"
          >
            {copied ? (
              <CheckCircle2 className="w-5 h-5 text-green-500" />
            ) : (
              <Copy className="w-5 h-5 text-gray-600 dark:text-gray-400" />
            )}
          </button>
        </div>
      </div>

      {/* Payment Options */}
      <div className="space-y-3 mb-6">
        <h4 className="text-sm font-medium text-gray-700 dark:text-gray-300">
          Pay with UPI App
        </h4>

        <div className="grid grid-cols-3 gap-3">
          <button
            onClick={() => handlePayNow('gpay')}
            className="flex flex-col items-center justify-center p-4 rounded-xl border-2 border-gray-200 dark:border-gray-600 hover:border-blue-500 dark:hover:border-blue-400 hover:bg-blue-50 dark:hover:bg-blue-900/20 transition-all duration-300"
          >
            <div className="w-12 h-12 rounded-full bg-white shadow-md flex items-center justify-center mb-2">
              <svg viewBox="0 0 24 24" className="w-8 h-8" fill="none">
                <path d="M12 24c6.627 0 12-5.373 12-12S18.627 0 12 0 0 5.373 0 12s5.373 12 12 12z" fill="#fff"/>
                <path d="M18.66 10.85l-3.38 3.38-1.88-1.88 3.38-3.38c.52-.52.52-1.36 0-1.88-.52-.52-1.36-.52-1.88 0l-3.38 3.38L9.64 8.59l3.38-3.38c1.56-1.56 4.08-1.56 5.64 0 1.56 1.56 1.56 4.08 0 5.64z" fill="#4285F4"/>
                <path d="M13.52 12.35l1.88 1.88-3.38 3.38c-1.56 1.56-4.08 1.56-5.64 0-1.56-1.56-1.56-4.08 0-5.64l3.38-3.38 1.88 1.88-3.38 3.38c-.52.52-.52 1.36 0 1.88.52.52 1.36.52 1.88 0l3.38-3.38z" fill="#34A853"/>
                <path d="M7.5 12.38L5.62 10.5c-.52-.52-.52-1.36 0-1.88l1.88 1.88L7.5 12.38z" fill="#FBBC04"/>
                <path d="M16.5 11.62l1.88 1.88c.52.52.52 1.36 0 1.88l-1.88-1.88v-1.88z" fill="#EA4335"/>
              </svg>
            </div>
            <span className="text-sm font-medium text-gray-700 dark:text-gray-300">GPay</span>
          </button>

          <button
            onClick={() => handlePayNow('phonepe')}
            className="flex flex-col items-center justify-center p-4 rounded-xl border-2 border-gray-200 dark:border-gray-600 hover:border-purple-500 dark:hover:border-purple-400 hover:bg-purple-50 dark:hover:bg-purple-900/20 transition-all duration-300"
          >
            <div className="w-12 h-12 rounded-full bg-[#5F259F] flex items-center justify-center mb-2">
              <svg viewBox="0 0 24 24" className="w-6 h-6" fill="white">
                <path d="M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-1 15v-4H8l5-6v4h3l-5 6z"/>
              </svg>
            </div>
            <span className="text-sm font-medium text-gray-700 dark:text-gray-300">PhonePe</span>
          </button>

          <button
            onClick={() => handlePayNow('paytm')}
            className="flex flex-col items-center justify-center p-4 rounded-xl border-2 border-gray-200 dark:border-gray-600 hover:border-blue-500 dark:hover:border-blue-400 hover:bg-blue-50 dark:hover:bg-blue-900/20 transition-all duration-300"
          >
            <div className="w-12 h-12 rounded-full bg-[#00BAF2] flex items-center justify-center mb-2">
              <span className="text-white font-bold text-xs">Paytm</span>
            </div>
            <span className="text-sm font-medium text-gray-700 dark:text-gray-300">Paytm</span>
          </button>
        </div>

        <button
          onClick={() => handlePayNow('upi')}
          className="w-full py-3 px-4 bg-gradient-to-r from-orange-500 to-pink-500 text-white rounded-xl font-semibold flex items-center justify-center gap-2 hover:shadow-lg transition-all duration-300"
        >
          <Smartphone className="w-5 h-5" />
          Open Any UPI App
        </button>
      </div>

      {/* QR Code Section */}
      <div className="border-t border-gray-200 dark:border-gray-700 pt-6">
        <button
          onClick={() => setShowQR(!showQR)}
          className="w-full flex items-center justify-center gap-2 text-gray-600 dark:text-gray-400 hover:text-gray-800 dark:hover:text-gray-200"
        >
          <QrCode className="w-5 h-5" />
          {showQR ? 'Hide QR Code' : 'Show QR Code'}
        </button>

        <AnimatePresence>
          {showQR && (
            <m.div
              initial={{ opacity: 0, height: 0 }}
              animate={{ opacity: 1, height: 'auto' }}
              exit={{ opacity: 0, height: 0 }}
              className="mt-4 flex flex-col items-center"
            >
              <div className="bg-white p-4 rounded-xl shadow-md">
                <QRCodeSVG
                  value={links.qrData}
                  size={200}
                  level="H"
                  includeMargin
                />
              </div>
              <p className="text-sm text-gray-500 dark:text-gray-400 mt-3 text-center">
                Scan with any UPI app to pay
              </p>
            </m.div>
          )}
        </AnimatePresence>
      </div>

      {/* Footer */}
      <div className="mt-6 pt-6 border-t border-gray-200 dark:border-gray-700">
        <div className="flex items-center justify-center gap-2 text-sm text-gray-500 dark:text-gray-400">
          <span>Reference:</span>
          <code className="px-2 py-1 bg-gray-100 dark:bg-gray-700 rounded font-mono text-xs">
            {transactionRef}
          </code>
        </div>
        <p className="text-xs text-gray-400 dark:text-gray-500 text-center mt-2">
          Save this reference for your records
        </p>
      </div>
    </m.div>
  )
}

export default UPIPayment
