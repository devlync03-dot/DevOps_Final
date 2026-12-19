"use client";

import { FormEvent, useState } from "react";
import Link from "next/link";

import { apiRequest, getErrorMessage } from "../../lib/api";

export default function RegisterPage() {
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setMessage("");
    setError("");
    const formElement = event.currentTarget;
    const form = new FormData(formElement);
    try {
      await apiRequest("/api/users/register", {
        method: "POST",
        body: JSON.stringify({
          email: form.get("email"),
          password: form.get("password"),
        }),
      });
      setMessage("Account created. You can now log in.");
      formElement.reset();
    } catch (reason) {
      setError(getErrorMessage(reason));
    }
  }

  return (
    <section className="form-panel">
      <h1>Register</h1>
      <form onSubmit={submit}>
        <label>Email <input name="email" type="email" required /></label>
        <label>Password <input name="password" type="password" minLength={8} required /></label>
        <button type="submit">Create account</button>
      </form>
      {message && <p>{message} <Link href="/login">Login</Link></p>}
      {error && <p className="error">{error}</p>}
    </section>
  );
}
