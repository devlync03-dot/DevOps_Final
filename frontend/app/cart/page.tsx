"use client";

import Link from "next/link";

import { useCart } from "../cart-context";

export default function CartPage() {
  const { items, remove } = useCart();
  const total = items.reduce(
    (sum, item) => sum + item.product.price * item.quantity,
    0,
  );

  return (
    <>
      <h1>Cart</h1>
      {items.length === 0 ? (
        <p>Your cart is empty. <Link href="/">Browse products</Link></p>
      ) : (
        <>
          <ul className="list">
            {items.map(({ product, quantity }) => (
              <li key={product.id}>
                <span>{product.name} × {quantity} — ${(product.price * quantity).toFixed(2)}</span>
                <button type="button" className="secondary" onClick={() => remove(product.id)}>
                  Remove
                </button>
              </li>
            ))}
          </ul>
          <p><strong>Total: ${total.toFixed(2)}</strong></p>
          <Link className="button-link" href="/checkout">Continue to checkout</Link>
        </>
      )}
    </>
  );
}
