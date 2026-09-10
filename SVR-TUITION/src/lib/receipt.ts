export interface ReceiptData {
  receiptNumber: string
  institutionName: string
  studentName: string
  studentEmail?: string
  payerName?: string
  amountPaise: number
  currency?: string
  paymentStatus: string
  paymentMethod?: string | null
  transactionId?: string | null
  description?: string | null
  month?: number | null
  year?: number | null
  createdAt: string
  paidAt?: string | null
}

export function formatAmount(amountPaise: number): string {
  return `INR ${(amountPaise / 100).toLocaleString('en-IN', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  })}`
}

export function formatDate(dateValue?: string | null): string {
  if (!dateValue) return 'N/A'

  try {
    return new Date(dateValue).toLocaleString('en-IN', {
      day: '2-digit',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
    })
  } catch {
    return 'N/A'
  }
}

export function getBillingPeriod(month?: number | null, year?: number | null): string {
  if (!month || !year) return 'General Fee'

  const monthLabel = new Date(year, month - 1, 1).toLocaleString('en-IN', { month: 'long' })
  return `${monthLabel} ${year}`
}

export function buildReceiptHtml(data: ReceiptData): string {
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Receipt ${data.receiptNumber}</title>
  <style>
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: "Segoe UI", Tahoma, sans-serif;
      background: #f3f6fb;
      color: #122338;
      padding: 24px;
    }
    .sheet {
      max-width: 760px;
      margin: 0 auto;
      background: #ffffff;
      border-radius: 14px;
      overflow: hidden;
      box-shadow: 0 14px 38px rgba(16, 29, 52, 0.14);
      border: 1px solid #d7dfeb;
    }
    .top {
      background: linear-gradient(135deg, #0f5fca, #2b8ae8);
      color: #ffffff;
      padding: 22px 26px;
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
    }
    .top h1 {
      margin: 0;
      font-size: 22px;
      letter-spacing: 0.3px;
    }
    .top p {
      margin: 4px 0 0;
      font-size: 13px;
      opacity: 0.95;
    }
    .badge {
      background: rgba(255, 255, 255, 0.18);
      border: 1px solid rgba(255, 255, 255, 0.28);
      border-radius: 999px;
      padding: 6px 12px;
      font-size: 12px;
      font-weight: 600;
      text-transform: uppercase;
      letter-spacing: 0.6px;
    }
    .body {
      padding: 24px 26px 10px;
    }
    .grid {
      display: grid;
      grid-template-columns: repeat(2, minmax(0, 1fr));
      gap: 10px 20px;
      margin-bottom: 18px;
    }
    .item {
      border: 1px solid #e1e7f2;
      border-radius: 10px;
      padding: 10px 12px;
      background: #f9fbff;
    }
    .label {
      margin: 0 0 4px;
      font-size: 11px;
      font-weight: 600;
      color: #5a6f8b;
      text-transform: uppercase;
      letter-spacing: 0.35px;
    }
    .value {
      margin: 0;
      font-size: 14px;
      color: #122338;
      word-break: break-word;
    }
    .amount {
      margin-top: 2px;
      font-size: 28px;
      font-weight: 800;
      color: #0f5fca;
      letter-spacing: 0.2px;
    }
    .note {
      border-top: 1px dashed #d4dded;
      padding: 16px 26px 22px;
      font-size: 12px;
      color: #4b617f;
      line-height: 1.5;
    }
    .actions {
      display: flex;
      justify-content: center;
      gap: 10px;
      padding: 0 26px 24px;
    }
    .btn {
      border: 1px solid #b8c6dd;
      border-radius: 8px;
      background: #f8fbff;
      color: #1b3d65;
      font-size: 13px;
      font-weight: 600;
      padding: 10px 14px;
      cursor: pointer;
    }
    .btn.primary {
      background: #1e6fd9;
      border-color: #1e6fd9;
      color: #ffffff;
    }
    @media print {
      body {
        padding: 0;
        background: #ffffff;
      }
      .sheet {
        box-shadow: none;
        border: none;
        border-radius: 0;
      }
      .actions {
        display: none;
      }
    }
    @media (max-width: 640px) {
      .grid {
        grid-template-columns: 1fr;
      }
      .top {
        flex-direction: column;
        align-items: flex-start;
      }
    }
  </style>
</head>
<body>
  <div class="sheet">
    <div class="top">
      <div>
        <h1>${data.institutionName}</h1>
        <p>Payment Receipt</p>
      </div>
      <span class="badge">${data.paymentStatus}</span>
    </div>

    <div class="body">
      <div class="grid">
        <div class="item">
          <p class="label">Receipt Number</p>
          <p class="value">${data.receiptNumber}</p>
        </div>
        <div class="item">
          <p class="label">Generated On</p>
          <p class="value">${formatDate(new Date().toISOString())}</p>
        </div>
        <div class="item">
          <p class="label">Student</p>
          <p class="value">${data.studentName}${data.studentEmail ? ` (${data.studentEmail})` : ''}</p>
        </div>
        <div class="item">
          <p class="label">Payer</p>
          <p class="value">${data.payerName || data.studentName}</p>
        </div>
        <div class="item">
          <p class="label">Billing Period</p>
          <p class="value">${getBillingPeriod(data.month, data.year)}</p>
        </div>
        <div class="item">
          <p class="label">Payment Method</p>
          <p class="value">${(data.paymentMethod || 'upi').toUpperCase()}</p>
        </div>
        <div class="item">
          <p class="label">Transaction ID</p>
          <p class="value">${data.transactionId || 'N/A'}</p>
        </div>
        <div class="item">
          <p class="label">Paid At</p>
          <p class="value">${formatDate(data.paidAt || data.createdAt)}</p>
        </div>
      </div>

      <div class="item">
        <p class="label">Description</p>
        <p class="value">${data.description || 'Tuition fee payment'}</p>
        <p class="amount">${formatAmount(data.amountPaise)}</p>
      </div>
    </div>

    <div class="note">
      This is a system-generated receipt for your records. For corrections or disputes, contact the tuition administration with receipt number ${data.receiptNumber}.
    </div>

    <div class="actions">
      <button class="btn" onclick="window.close()">Close</button>
      <button class="btn primary" onclick="window.print()">Print Receipt</button>
    </div>
  </div>
</body>
</html>`
}

export function openReceiptWindow(data: ReceiptData): void {
  if (typeof window === 'undefined') return

  // Dispatch custom event to trigger the in-app ReceiptModal component
  const event = new CustomEvent('svr:show-receipt', { detail: data })
  window.dispatchEvent(event)
}

export const showReceipt = openReceiptWindow
