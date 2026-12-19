"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";

import { useCart } from "../cart-context";
import { apiRequest, getErrorMessage } from "../../lib/api";

export default function CheckoutPage() {
  const router = useRouter();
  const { items, clear } = useCart();
  const [error, setError] = useState("");
  const [submitting, setSubmitting] = useState(false);

  async function checkout() {
    setError("");
    setSubmitting(true);
    try {
      await apiRequest("/api/orders", {
        method: "POST",
        body: JSON.stringify({
          items: items.map(({ product, quantity }) => ({
            product_id: product.id,
            quantity,
          })),
        }),
      });
      clear();
      router.push("/orders");
    } catch (reason) {
      setError(getErrorMessage(reason));
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <>
      <h1>Checkout</h1>
      {items.length === 0 ? (
        <p>Your cart is empty. <Link href="/">Browse products</Link></p>
      ) : (
        <>
          <p>Items: {items.reduce((sum, item) => sum + item.quantity, 0)}</p>
          <button type="button" onClick={checkout} disabled={submitting}>
            {submitting ? "Placing order..." : "Place order"}
          </button>
        </>
      )}
      {error && <p className="error">{error}</p>}
    </>
  );
}
