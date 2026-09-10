'use client'

import * as React from 'react'
import { cn } from '@/lib/utils'
import { Label } from '@/components/ui/label'
import { Input } from '@/components/ui/input'
import { AlertCircle, HelpCircle } from 'lucide-react'

/**
 * FormFieldWrapper - Standardized form field with label, help text, and error display (UX-005)
 * 
 * Features:
 * - Consistent label styling
 * - Optional help text (tooltip or inline)
 * - Inline field-level error display
 * - Proper ARIA attributes for accessibility
 * - Loading state support
 */

interface FormFieldWrapperProps {
  label: string
  htmlFor?: string
  required?: boolean
  error?: string
  helpText?: string
  children: React.ReactNode
  className?: string
}

export function FormFieldWrapper({
  label,
  htmlFor,
  required,
  error,
  helpText,
  children,
  className,
}: FormFieldWrapperProps) {
  const generatedId = React.useId()
  const id = htmlFor || generatedId
  const errorId = `${id}-error`
  const helpId = `${id}-help`

  return (
    <div className={cn('space-y-2', className)}>
      {/* Label Row */}
      <div className="flex items-center justify-between gap-2">
        <Label
          htmlFor={id}
          className={cn(
            'text-sm font-medium',
            error && 'text-destructive',
            required && "after:content-['_*'] after:text-destructive"
          )}
        >
          {label}
        </Label>
        {helpText && !error && (
          <span
            id={helpId}
            className="flex items-center gap-1 text-xs text-muted-foreground"
          >
            <HelpCircle className="w-3 h-3" />
            <span className="hidden sm:inline">{helpText}</span>
          </span>
        )}
      </div>

      {/* Field Content */}
      <div>
        {React.isValidElement(children)
          ? React.cloneElement(children as React.ReactElement<Record<string, unknown>>, {
              id,
              'aria-invalid': !!error,
              'aria-describedby': error ? errorId : helpText ? helpId : undefined,
              className: cn(
                (children as React.ReactElement<{ className?: string }>).props.className,
                error && 'border-destructive focus-visible:ring-destructive/50'
              ),
            })
          : children}
      </div>

      {/* Error Message */}
      {error && (
        <p
          id={errorId}
          role="alert"
          className="flex items-center gap-1.5 text-sm text-destructive animate-in fade-in-0 slide-in-from-top-1"
        >
          <AlertCircle className="w-3.5 h-3.5 shrink-0" />
          {error}
        </p>
      )}

      {/* Help Text (mobile fallback) */}
      {helpText && !error && (
        <p className="text-xs text-muted-foreground sm:hidden">{helpText}</p>
      )}
    </div>
  )
}

/**
 * FormSummaryErrors - Display form-level errors at the top
 */
interface FormSummaryErrorsProps {
  errors: string[]
  className?: string
}

export function FormSummaryErrors({ errors, className }: FormSummaryErrorsProps) {
  if (errors.length === 0) return null

  return (
    <div
      role="alert"
      className={cn(
        'rounded-xl border border-destructive/30 bg-destructive/5 p-4',
        className
      )}
    >
      <div className="flex items-start gap-3">
        <AlertCircle className="w-5 h-5 text-destructive shrink-0 mt-0.5" />
        <div className="space-y-1">
          <p className="text-sm font-medium text-destructive">
            Please fix the following errors:
          </p>
          <ul className="list-disc list-inside text-sm text-destructive/80 space-y-0.5">
            {errors.map((error, index) => (
              <li key={index}>{error}</li>
            ))}
          </ul>
        </div>
      </div>
    </div>
  )
}

/**
 * FormLoadingOverlay - Overlay while form is submitting
 */
interface FormLoadingOverlayProps {
  isSubmitting: boolean
  message?: string
}

export function FormLoadingOverlay({
  isSubmitting,
  message = 'Saving...',
}: FormLoadingOverlayProps) {
  if (!isSubmitting) return null

  return (
    <div className="absolute inset-0 bg-background/80 backdrop-blur-sm flex items-center justify-center z-10 rounded-xl">
      <div className="flex items-center gap-3">
        <div className="w-5 h-5 border-2 border-primary border-t-transparent rounded-full animate-spin" />
        <span className="text-sm font-medium text-muted-foreground">{message}</span>
      </div>
    </div>
  )
}

/**
 * SelectField - Styled select with FormFieldWrapper patterns
 */
interface SelectFieldProps extends React.SelectHTMLAttributes<HTMLSelectElement> {
  options: { value: string; label: string }[]
  placeholder?: string
}

export const SelectField = React.forwardRef<HTMLSelectElement, SelectFieldProps>(
  ({ options, placeholder, className, ...props }, ref) => {
    return (
      <select
        ref={ref}
        className={cn(
          'flex h-10 w-full rounded-xl border border-input bg-background px-3 py-2',
          'text-sm ring-offset-background',
          'focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2',
          'disabled:cursor-not-allowed disabled:opacity-50',
          className
        )}
        {...props}
      >
        {placeholder && (
          <option value="" disabled>
            {placeholder}
          </option>
        )}
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
    )
  }
)
SelectField.displayName = 'SelectField'
