import * as React from "react"

import { cn } from "@/lib/utils"

function Textarea({ className, ...props }: React.ComponentProps<"textarea">) {
  return (
    <textarea
      data-slot="textarea"
      className={cn(
        "placeholder:text-muted-foreground selection:bg-primary selection:text-primary-foreground",
        "flex min-h-[100px] w-full rounded-xl border-2 border-border/50 bg-background/50 px-4 py-2.5 text-base shadow-sm",
        "outline-none transition-[border-color,background-color,box-shadow] duration-200 ease-out",
        "disabled:pointer-events-none disabled:cursor-not-allowed disabled:opacity-50",
        "md:text-sm",
        "focus-visible:border-primary/50 focus-visible:ring-2 focus-visible:ring-primary/20 focus-visible:bg-background focus-visible:shadow-lg focus-visible:shadow-primary/10",
        "hover:border-border hover:bg-background/80",
        "aria-invalid:ring-destructive/20 dark:aria-invalid:ring-destructive/40 aria-invalid:border-destructive",
        "dark:bg-input/20 dark:border-input dark:hover:bg-input/30 dark:focus-visible:bg-input/40",
        className
      )}
      {...props}
    />
  )
}

export { Textarea }
