import os

import httpx
from fastapi import HTTPException


def get_product_service_url() -> str:
    url = os.getenv("PRODUCT_SERVICE_URL")
    if not url:
        raise RuntimeError("PRODUCT_SERVICE_URL environment variable is required")
    return url.rstrip("/")


def get_product(client: httpx.Client, product_id: int) -> dict:
    try:
        response = client.get(f"{get_product_service_url()}/products/{product_id}")
    except httpx.RequestError:
        raise HTTPException(status_code=503, detail="Product service unavailable")

    if response.status_code == 404:
        raise HTTPException(status_code=404, detail="Product not found")
    if response.status_code >= 500:
        raise HTTPException(status_code=503, detail="Product service unavailable")
    if response.status_code != 200:
        raise HTTPException(status_code=502, detail="Invalid response from product service")
    return response.json()


def reduce_product_stock(
    client: httpx.Client,
    product_id: int,
    quantity: int,
) -> dict:
    try:
        response = client.patch(
            f"{get_product_service_url()}/products/{product_id}/stock",
            json={"quantity": quantity},
        )
    except httpx.RequestError:
        raise HTTPException(status_code=503, detail="Product service unavailable")

    if response.status_code == 400:
        raise HTTPException(status_code=400, detail="Insufficient stock")
    if response.status_code == 404:
        raise HTTPException(status_code=404, detail="Product not found")
    if response.status_code >= 500:
        raise HTTPException(status_code=503, detail="Product service unavailable")
    if response.status_code != 200:
        raise HTTPException(status_code=502, detail="Invalid response from product service")
    return response.json()
