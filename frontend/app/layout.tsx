import type { Metadata } from "next";
import Link from "next/link";

import { CartProvider } from "./cart-context";
import "./globals.css";

export const metadata: Metadata = {
  title: "Simple Shop",
  description: "A minimal e-commerce storefront",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <body>
        <CartProvider>
          <header className="site-header">
            <Link href="/" className="brand">Simple Shop</Link>
            <nav aria-label="Main navigation">
              <Link href="/">Products</Link>
              <Link href="/cart">Cart</Link>
              <Link href="/orders">Order history</Link>
              <Link href="/login">Login</Link>
              <Link href="/register">Register</Link>
            </nav>
          </header>
          <main className="container">{children}</main>
        </CartProvider>
      </body>
    </html>
  );
}
