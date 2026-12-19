from contextlib import asynccontextmanager

import httpx
from fastapi import Depends, FastAPI, HTTPException, status
from prometheus_fastapi_instrumentator import Instrumentator
from sqlalchemy.orm import Session

from .auth import get_current_user_id
from .database import Base, engine, get_db
from .models import Order, OrderItem
from .product_client import get_product, reduce_product_stock
from .schemas import CreateOrderRequest, OrderResponse


@asynccontextmanager
async def lifespan(app: FastAPI):
    # create_all is simple for this phase; migrations can be added later.
    Base.metadata.create_all(bind=engine)
    yield


app = FastAPI(title="Order Service", lifespan=lifespan)
Instrumentator().instrument(app).expose(app)


@app.post(
    "/orders",
    response_model=OrderResponse,
    status_code=status.HTTP_201_CREATED,
)
def create_order(
    payload: CreateOrderRequest,
    db: Session = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
):
    checked_items = []

    try:
        with httpx.Client(timeout=3.0) as client:
            # Check all products before reducing stock to avoid partial stock changes.
            for item in payload.items:
                product = get_product(client, item.product_id)
                if product["stock"] < item.quantity:
                    raise HTTPException(status_code=400, detail="Insufficient stock")
                checked_items.append(
                    {
                        "product_id": item.product_id,
                        "quantity": item.quantity,
                        "price": float(product["price"]),
                    }
                )

            for item in checked_items:
                reduce_product_stock(
                    client,
                    item["product_id"],
                    item["quantity"],
                )
    except httpx.RequestError:
        raise HTTPException(status_code=503, detail="Product service unavailable")

    total = round(
        sum(item["price"] * item["quantity"] for item in checked_items),
        2,
    )
    order = Order(user_id=user_id, total=total, status="confirmed")
    order.items = [OrderItem(**item) for item in checked_items]
    db.add(order)
    db.commit()
    db.refresh(order)
    return order


@app.get("/orders", response_model=list[OrderResponse])
def list_orders(
    db: Session = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
):
    return db.query(Order).filter(Order.user_id == user_id).order_by(Order.id).all()


@app.get("/health")
def health():
    return {"status": "ok"}
