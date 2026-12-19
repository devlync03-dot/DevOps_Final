"use client";

import { FormEvent, useState } from "react";
import { useRouter } from "next/navigation";

import { apiRequest, getErrorMessage } from "../../lib/api";

type LoginResponse = { access_token: string; token_type: string };

export default function LoginPage() {
  const router = useRouter();
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    const form = new FormData(event.currentTarget);
    try {
      const result = await apiRequest<LoginResponse>("/api/users/login", {
        method: "POST",
        body: JSON.stringify({
          email: form.get("email"),
          password: form.get("password"),
        }),
      });
      window.localStorage.setItem("access_token", result.access_token);
      router.push("/orders");
    } catch (reason) {
      setError(getErrorMessage(reason));
    }
  }

  return (
    <section className="form-panel">
      <h1>Login</h1>
      <form onSubmit={submit}>
        <label>Email <input name="email" type="email" required /></label>
        <label>Password <input name="password" type="password" required /></label>
        <button type="submit">Login</button>
      </form>
      {error && <p className="error">{error}</p>}
    </section>
  );
}
