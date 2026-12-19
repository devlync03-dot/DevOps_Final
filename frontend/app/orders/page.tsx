"use client";

import { useEffect, useState } from "react";
import Link from "next/link";

import { apiRequest, getToken } from "../../lib/api";

type Order = {
  id: number;
  total: number;
  status: string;
  items: { product_id: number; quantity: number; price: number }[];
};

export default function OrdersPage() {
  const [orders, setOrders] = useState<Order[]>([]);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    if (!getToken()) {
      setError("Please log in to view your orders.");
      setLoading(false);
      return;
    }
    apiRequest<Order[]>("/api/orders")
      .then(setOrders)
      .catch((reason: Error) => setError(reason.message))
      .finally(() => setLoading(false));
  }, []);

  return (
    <>
      <h1>Order history</h1>
      {loading && <p>Loading orders...</p>}
      {error && <p className="error">{error} <Link href="/login">Login</Link></p>}
      {!loading && !error && orders.length === 0 && <p>You have no orders yet.</p>}
      <section className="order-list">
        {orders.map((order) => (
          <article className="card" key={order.id}>
            <h2>Order #{order.id}</h2>
            <p>Status: {order.status}</p>
            <p>Total: ${order.total.toFixed(2)}</p>
            <ul>
              {order.items.map((item, index) => (
                <li key={`${item.product_id}-${index}`}>
                  Product #{item.product_id} × {item.quantity}
                </li>
              ))}
            </ul>
          </article>
        ))}
      </section>
    </>
  );
}
