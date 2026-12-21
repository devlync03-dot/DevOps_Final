"use client";

import { useEffect, useState } from "react";

import { Product, useCart } from "./cart-context";
import { apiRequest } from "../lib/api";

export default function ProductsPage() {
  const [products, setProducts] = useState<Product[]>([]);
  const [error, setError] = useState("");
  const { add } = useCart();

  useEffect(() => {
    apiRequest<Product[]>("/api/products")
      .then(setProducts)
      .catch((reason: Error) => setError(reason.message));
  }, []);

  return (
    <>
      <h1 style={{ color: "blue" }}>Products</h1>
      {error && <p className="error">{error}</p>}
      {!products.length && !error && <p>Loading products...</p>}
      <section className="product-grid">
        {products.map((product) => (
          <article className="card" key={product.id}>
            <h2>{product.name}</h2>
            <p>{product.description}</p>
            <p>${product.price.toFixed(2)}</p>
            <p>In stock: {product.stock}</p>
            <button
              type="button"
              onClick={() => add(product)}
              disabled={product.stock < 1}
            >
              Add to cart
            </button>
          </article>
        ))}
      </section>
    </>
  );
}
