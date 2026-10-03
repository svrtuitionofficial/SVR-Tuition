'use client'

import { useId, useMemo, useState } from 'react'
import { Input } from '@/components/ui/input'
import { SelectField } from '@/components/ui/select-field'

export interface SelectOption {
  value: string
  label: string
}

interface SearchableSelectProps {
  value: string
  onChange: (value: string) => void
  options: SelectOption[]
  label?: string
  placeholder?: string
  disabled?: boolean
  required?: boolean
  /** Show the filter box above the select (Flutter `AppSelect(searchable: true)`); default when > 8 options. */
  searchable?: boolean
}

/** Native `<select>` with an optional filter box for long people / batch lists. */
export function SearchableSelect({ value, onChange, options, label, placeholder = 'Select...', disabled, required, searchable }: SearchableSelectProps) {
  const id = useId()
  const [filter, setFilter] = useState('')
  const showFilter = searchable ?? options.length > 8
  const shown = useMemo(() => {
    const q = filter.trim().toLowerCase()
    if (!q) return options
    const current = options.find((o) => o.value === value)
    const matched = options.filter((o) => o.label.toLowerCase().includes(q))
    // Keep the selected option visible so the select never shows a value it has no option for.
    return current && !matched.includes(current) ? [current, ...matched] : matched
  }, [options, filter, value])

  return (
    <div className="space-y-1.5">
      {label && (
        <label htmlFor={id} className="text-sm font-medium">
          {label}
          {required && <span className="ml-0.5 text-destructive">*</span>}
        </label>
      )}
      {showFilter && (
        <Input
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
          placeholder={`Filter ${label ? label.toLowerCase() : 'options'}...`}
          disabled={disabled}
          aria-label={`Filter ${label ?? 'options'}`}
          className="h-9"
        />
      )}
      <SelectField id={id} value={value} onChange={(e) => onChange(e.target.value)} disabled={disabled} required={required}>
        <option value="">{placeholder}</option>
        {shown.map((o) => (
          <option key={o.value} value={o.value}>
            {o.label}
          </option>
        ))}
      </SelectField>
    </div>
  )
}
